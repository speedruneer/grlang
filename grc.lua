-- grc_structs_fixed2.lua
-- Fixed while loop detection and improved NASM comments for readability.
-- Usage: lua grc_structs_fixed2.lua input.gr output.asm

local infile = arg[1]
local outfile = arg[2]
if not infile or not outfile then
    print("Usage: lua grc_structs_fixed2.lua input.gr output.asm")
    os.exit(1)
end

local src = io.open(infile, "r"):read("*a")
-- strip // comments and normalize
src = src:gsub("//[^\n]*", "")
src = src:gsub("\r\n", "\n")

-- config
local default_bits = 32
local bits = default_bits

local size_directive = { [1]="db", [2]="dw", [4]="dd", [8]="dq" }
local type_sizes = {
    uint8=1,int8=1,char=1,bool=1,
    uint16=2,int16=2,
    uint32=4,int32=4,float32=4,float=4,
    uint64=8,int64=8,float64=8,double=8,void=0
}

-- bookkeeping
local struct_defs = {}       -- struct name -> {members = { {name,type,size,offset} }, size}
local instances = {}         -- instance name -> struct type
local instances_by_type = {} -- struct type -> list of instances
local data_entries = {}      -- name -> {kind="var"/"istruc"/"array", dir=..., init=... , istruc_type=..., elem=..., length=..., size=...}
local code_lines = {}
local str_temps = {}
local tmpstr_count = 0
local needs_memcpy = false

-- helpers
local function trim(s) return (s:gsub("^%s*(.-)%s*$","%1")) end
local function add_data_var(name, dir, init)
    if not data_entries[name] then
        data_entries[name] = {kind="var", dir=dir or "dd", init=init}
        code_lines[#code_lines+1] = string.format("; DECLARE VAR: %s (%s)", name, dir or "dd")
    end
end
local function add_instance(name, struct_type)
    instances[name] = struct_type
    data_entries[name] = { kind="istruc", istruc_type = struct_type, size = struct_defs[struct_type].size }
    instances_by_type[struct_type] = instances_by_type[struct_type] or {}
    table.insert(instances_by_type[struct_type], name)
    code_lines[#code_lines+1] = string.format("; DECLARE INSTANCE: %s of %s (size=%d)", name, struct_type, struct_defs[struct_type].size)
end
local function add_array(name, elemtype, len)
    local esz = type_sizes[elemtype] or (struct_defs[elemtype] and struct_defs[elemtype].size) or 4
    data_entries[name] = { kind="array", elem = elemtype, length = len, size = esz * len, esz = esz }
    code_lines[#code_lines+1] = string.format("; DECLARE ARRAY: %s [%d] of %s (elem_size=%d total=%d)", name, len, elemtype, esz, esz * len)
end

-- float helpers (optional)
local has_pack = pcall(function() return string.pack end)
local function float32_to_hex(f)
    if not has_pack then return nil end
    local packed = string.pack("<f", tonumber(f))
    local v = 0
    for i=1,#packed do v = v + string.byte(packed,i) * (2 ^ ((i-1)*8)) end
    return string.format("0x%08x", v)
end

-- parse struct blocks (first pass)
local lines = {}
for L in src:gmatch("[^\n]*\n") do lines[#lines+1] = L end

local i = 1
while i <= #lines do
    local ln = lines[i]
    local t = trim(ln)
    if t:match("^#bits%s+64") then bits = 64 end
    if t:match("^#bits%s+32") then bits = 32 end
    -- struct definition
    if t:match("^struct%s+%w+%s*{") then
        local sname = t:match("^struct%s+([%w_]+)")
        local members = {}
        local offset = 0
        i = i + 1
        while i <= #lines do
            local l2 = trim(lines[i])
            if l2:match("^}") then break end
            local typ, mname = l2:match("^(%w+)%s+([%w_]+)%s*;")
            if typ and mname then
                local sz = type_sizes[typ] or (struct_defs[typ] and struct_defs[typ].size) or 0
                members[#members+1] = {name=mname, type=typ, size=sz, offset=offset}
                offset = offset + sz
            end
            i = i + 1
        end
        struct_defs[sname] = { members = members, size = offset }
    end
    i = i + 1
end

-- Basic expression writer for simple cases used in examples.
local function emit_expr_load(expr, dst_reg)
    expr = trim(expr)
    code_lines[#code_lines+1] = string.format("; EXPR -> load `%s` into %s", expr, dst_reg)
    if expr:match('^"') then
        tmpstr_count = tmpstr_count + 1
        local name = "_str_tmp" .. tmpstr_count
        local val = expr:match('^"(.*)"$') or ""
        data_entries[name] = {kind="var", dir="db", init = string.format('"%s", 0', val)}
        code_lines[#code_lines+1] = string.format("MOV %s, %s ; load address of string literal", dst_reg, name)
        return
    end
    if expr:match("^0x[%da-fA-F]+$") or expr:match("^%d+$") then
        code_lines[#code_lines+1] = string.format("MOV %s, %s ; immediate", dst_reg, expr)
        return
    end
    -- simple identifier -> load DWORD[ident]
    if expr:match("^%w+$") then
        code_lines[#code_lines+1] = string.format("MOV %s, DWORD[%s] ; load var", dst_reg, expr)
        return
    end
    -- binary form a + b where operands are identifiers or literals
    local a,op,b = expr:match("^(%S+)%s*([%+%-%*%/])%s*(%S+)$")
    if a and op and b then
        code_lines[#code_lines+1] = string.format("MOV %s, DWORD[%s] ; left operand", dst_reg, a)
        local tmp = (dst_reg == "eax" and "ebx") or "ebx"
        if b:match("^%d+$") or b:match("^0x[%da-fA-F]+$") then
            code_lines[#code_lines+1] = string.format("MOV %s, %s ; right immediate", tmp, b)
        else
            code_lines[#code_lines+1] = string.format("MOV %s, DWORD[%s] ; right operand", tmp, b)
        end
        if op == "+" then code_lines[#code_lines+1] = string.format("ADD %s, %s ; add", dst_reg, tmp)
        elseif op == "-" then code_lines[#code_lines+1] = string.format("SUB %s, %s ; subtract", dst_reg, tmp)
        elseif op == "*" then code_lines[#code_lines+1] = string.format("IMUL %s, %s ; multiply", dst_reg, tmp)
        elseif op == "/" then
            code_lines[#code_lines+1] = "MOV edx, 0 ; prepare for div"
            code_lines[#code_lines+1] = string.format("DIV %s ; divide EAX by %s (simple)", tmp, tmp)
        end
        return
    end
    code_lines[#code_lines+1] = string.format("; unhandled expr %s", expr)
end

-- helpers to resolve member accesses robustly

local function resolve_base_string(base_str)
    base_str = trim(base_str)
    -- array element literal: name[NUMBER]
    local arrname, idx = base_str:match("^([%w_]+)%s*%[%s*(%d+)%s*%]$")
    if arrname then
        local info = data_entries[arrname]
        if info and (info.kind == "array" or info.kind == "array_primitive") then
            local elemtype = info.elem
            local esz = info.esz or (type_sizes[elemtype] or (struct_defs[elemtype] and struct_defs[elemtype].size) or 4)
            local stype = elemtype
            if struct_defs[elemtype] then
                local extra = tonumber(idx) * esz
                return { mode="array", instance=arrname, stype=stype, extra_offset=extra }
            else
                return nil
            end
        else
            -- fallback to unresolved
        end
    end

    -- simple instance name?
    if instances[base_str] then
        local stype = instances[base_str]
        return { mode="direct", instance=base_str, stype=stype, extra_offset=0 }
    end

    -- maybe used as type and there's a unique instance of that type
    if struct_defs[base_str] and instances_by_type[base_str] and #instances_by_type[base_str] == 1 then
        local inst = instances_by_type[base_str][1]
        return { mode="direct", instance=inst, stype=base_str, extra_offset=0 }
    end

    -- maybe it's a pointer variable (heuristic)
    local ent = data_entries[base_str]
    if ent and ent.kind == "var" then
        if ent.dir == "dd" or ent.dir == "dq" or ent.dir == nil then
            return { mode="pointer", instance=base_str, stype=nil, extra_offset=0 }
        end
    end

    return nil
end

local function find_member_offset(stype, member)
    local sdef = struct_defs[stype]
    if not sdef then return nil end
    for _,m in ipairs(sdef.members) do
        if m.name == member then return m.offset, m.size, m.type end
    end
    return nil
end

local function emit_member_write(base_expr_str, member, rhs_expr, source_line)
    code_lines[#code_lines+1] = string.format("; SOURCE: %s", source_line or (base_expr_str.."."..member.." = "..rhs_expr))
    local baseinfo = resolve_base_string(base_expr_str)
    if not baseinfo then
        code_lines[#code_lines+1] = string.format("; unresolved member write: %s.%s = %s", base_expr_str, member, rhs_expr)
        return
    end
    local stype = baseinfo.stype
    if not stype then
        if struct_defs[base_expr_str] then stype = base_expr_str end
        if not stype then
            code_lines[#code_lines+1] = string.format("; cannot determine struct type for pointer '%s' -> abort member write", base_expr_str)
            return
        end
    end
    local moff, msize = find_member_offset(stype, member)
    if not moff then
        code_lines[#code_lines+1] = string.format("; unknown member %s in %s", member, stype); return
    end
    local total_offset = moff + (baseinfo.extra_offset or 0)
    local reg = (bits==64) and "rax" or "eax"
    emit_expr_load(rhs_expr, reg)
    if baseinfo.mode == "direct" or baseinfo.mode == "array" then
        local dir = (msize==2) and "WORD" or ((msize==4) and "DWORD" or ((msize==1) and "BYTE" or "QWORD"))
        if baseinfo.extra_offset and baseinfo.extra_offset ~= 0 then
            code_lines[#code_lines+1] = string.format("; STORE %s.%s (offset %d) <- %s", baseinfo.instance, member, total_offset, rhs_expr)
            code_lines[#code_lines+1] = string.format("MOV %s [%s + %d], %s", dir, baseinfo.instance, total_offset, reg)
        else
            code_lines[#code_lines+1] = string.format("; STORE %s.%s <- %s", baseinfo.instance, member, rhs_expr)
            code_lines[#code_lines+1] = string.format("MOV %s [%s + %s.%s], %s", dir, baseinfo.instance, stype, member, reg)
        end
    elseif baseinfo.mode == "pointer" then
        local ptrreg = (bits==64) and "rax" or "eax"
        code_lines[#code_lines+1] = string.format("; STORE via pointer %s->%s (offset %d)", baseinfo.instance, member, total_offset)
        code_lines[#code_lines+1] = string.format("MOV %s, DWORD [%s] ; load pointer value", ptrreg, baseinfo.instance)
        if total_offset ~= 0 then code_lines[#code_lines+1] = string.format("ADD %s, %d", ptrreg, total_offset) end
        local dir = (msize==2) and "WORD" or ((msize==4) and "DWORD" or ((msize==1) and "BYTE" or "QWORD"))
        code_lines[#code_lines+1] = string.format("MOV %s [ %s ], %s", dir, ptrreg, reg)
    end
end

local function emit_member_read(destvar, base_expr_str, member, source_line)
    code_lines[#code_lines+1] = string.format("; SOURCE: %s", source_line or (destvar.." = "..base_expr_str.."."..member))
    local baseinfo = resolve_base_string(base_expr_str)
    if not baseinfo then
        code_lines[#code_lines+1] = string.format("; unresolved member read: %s.%s", base_expr_str, member)
        return
    end
    local stype = baseinfo.stype
    if not stype then
        if struct_defs[base_expr_str] then stype = base_expr_str end
        if not stype then
            code_lines[#code_lines+1] = string.format("; cannot determine struct type for pointer '%s' -> abort member read", base_expr_str)
            return
        end
    end
    local moff, msize = find_member_offset(stype, member)
    if not moff then code_lines[#code_lines+1] = string.format("; unknown member %s in %s", member, stype); return end
    local total_offset = moff + (baseinfo.extra_offset or 0)
    local reg = (bits==64) and "rax" or "eax"
    if baseinfo.mode == "direct" or baseinfo.mode == "array" then
        local dir = (msize==2) and "WORD" or ((msize==4) and "DWORD" or ((msize==1) and "BYTE" or "QWORD"))
        if baseinfo.extra_offset and baseinfo.extra_offset ~= 0 then
            code_lines[#code_lines+1] = string.format("; LOAD %s[%s + %d] -> %s", baseinfo.instance, baseinfo.instance, total_offset, destvar)
            code_lines[#code_lines+1] = string.format("MOV %s, %s[%s + %d]", reg, dir, baseinfo.instance, total_offset)
        else
            code_lines[#code_lines+1] = string.format("; LOAD %s.%s -> %s", baseinfo.instance, member, destvar)
            code_lines[#code_lines+1] = string.format("MOV %s, %s[%s + %s.%s]", reg, dir, baseinfo.instance, stype, member)
        end
        code_lines[#code_lines+1] = string.format("MOV DWORD[%s], %s", destvar, reg)
        add_data_var(destvar, "dd", "0")
    elseif baseinfo.mode == "pointer" then
        local ptrreg = (bits==64) and "rax" or "eax"
        code_lines[#code_lines+1] = string.format("; LOAD via pointer %s->%s -> %s", baseinfo.instance, member, destvar)
        code_lines[#code_lines+1] = string.format("MOV %s, DWORD [%s] ; load pointer", ptrreg, baseinfo.instance)
        if total_offset ~= 0 then code_lines[#code_lines+1] = string.format("ADD %s, %d", ptrreg, total_offset) end
        local dir = (msize==2) and "WORD" or ((msize==4) and "DWORD" or ((msize==1) and "BYTE" or "QWORD"))
        code_lines[#code_lines+1] = string.format("MOV %s, %s [%s]", reg, dir, ptrreg)
        code_lines[#code_lines+1] = string.format("MOV DWORD[%s], %s", destvar, reg)
        add_data_var(destvar, "dd", "0")
    end
end

-- main pass: parse again and emit code_lines
i = 1
local if_count, while_count = 0,0
while i <= #lines do
    local raw = lines[i]
    local line = trim(raw)
    if line == "" then
        -- skip
    elseif line:match("^#") then
        -- pass through includes/defines
        if line:match("^#include%s+<(.+)>") then
            local inc = line:match("^#include%s+<(.+)>")
            code_lines[#code_lines+1] = string.format("; INCLUDE %s", inc)
            code_lines[#code_lines+1] = string.format("%%include \"%s.s\"", inc:gsub("%.gr",""))
        elseif line:match("^#define%s+(.+)") then
            local n = line:match("^#define%s+(.+)")
            code_lines[#code_lines+1] = string.format("; DEFINE %s", n)
            code_lines[#code_lines+1] = string.format("%%define %s", n)
        end
    elseif line:match("^struct%s+%w+%s*{") then
        -- skip body already parsed
        while not trim(lines[i]):match("^}") do i = i + 1 end
    else
        -- Declarations: support arrays: "Type name = expr;" OR "Type name;" OR "Type name[N];"
        local tname, name, rhs = line:match("^(%w+)%s+([%w_]+)%s*=%s*(.-)%s*;")
        if not tname then
            tname, name = line:match("^(%w+)%s+([%w_]+)%s*;")
        end
        -- array declaration
        local atype, aname, alen = line:match("^(%w+)%s+([%w_]+)%s*%[%s*(%d+)%s*%]%s*;")
        if atype and aname and alen then
            if struct_defs[atype] then
                add_array(aname, atype, tonumber(alen))
            else
                local sz = type_sizes[atype] or 1
                local dir = (sz==1 and "db") or (sz==2 and "dw") or (sz==4 and "dd") or "db"
                data_entries[aname] = { kind="array_primitive", elem=atype, length=tonumber(alen), size = sz * tonumber(alen), dir = dir }
                code_lines[#code_lines+1] = string.format("; DECLARE PRIMITIVE ARRAY: %s [%d] (%s)", aname, tonumber(alen), dir)
            end
            i = i + 1; goto continue_loop
        end

        if tname and name then
            -- if tname is a struct
            if struct_defs[tname] then
                add_instance(name, tname)
                if rhs and rhs ~= "" then
                    code_lines[#code_lines+1] = string.format("; note: initializer for struct instance '%s' not implemented", name)
                end
            else
                -- primitive type variable
                local sz = type_sizes[tname] or 4
                local dir = "dd"; if sz == 1 then dir = "db" elseif sz == 2 then dir="dw" elseif sz == 8 then dir="dq" end
                add_data_var(name, dir, "0")
                if rhs and rhs ~= "" then
                    code_lines[#code_lines+1] = string.format("; INIT VAR %s = %s", name, rhs)
                    if rhs:match("^%d+$") or rhs:match("^0x[%da-fA-F]+$") then
                        if dir == "dd" then
                            code_lines[#code_lines+1] = string.format("MOV DWORD[%s], %s ; %s = %s", name, rhs, name, rhs)
                        elseif dir == "dw" then
                            code_lines[#code_lines+1] = string.format("MOV WORD[%s], %s ; %s = %s", name, rhs, name, rhs)
                        else
                            code_lines[#code_lines+1] = string.format("MOV %s[%s], %s ; %s = %s", dir, name, rhs, name, rhs)
                        end
                    else
                        local reg = (bits==64) and "rax" or "eax"
                        emit_expr_load(rhs, reg)
                        if dir == "dq" then code_lines[#code_lines+1] = string.format("MOV QWORD[%s], %s ; store init", name, reg)
                        else code_lines[#code_lines+1] = string.format("MOV DWORD[%s], %s ; store init", name, reg) end
                    end
                end
            end
        else
            -- assignment, streams, increments, members, while/if, function simple patterns
            -- streams: lhs << "str";
            local lhs, rhs = line:match("^(%S+)%s*<<%s*(.-)%s*;")
            if lhs and rhs then
                code_lines[#code_lines+1] = string.format("; STREAM << : %s << %s", lhs, rhs)
                local s = rhs:match('^"(.*)"$')
                if s then
                    tmpstr_count = tmpstr_count + 1
                    local tmpn = "_str_tmp"..tmpstr_count
                    data_entries[tmpn] = {kind="var", dir="db", init = string.format('"%s", 0', s)}
                    code_lines[#code_lines+1] = string.format("memcpy %s, %s ; append literal", lhs, tmpn)
                    needs_memcpy = true
                else
                    code_lines[#code_lines+1] = string.format("memcpy %s, %s ; append buffer", lhs, rhs)
                    needs_memcpy = true
                end
            else
                -- stream right
                lhs, rhs = line:match("^(%S+)%s*>>%s*(.-)%s*;")
                if lhs and rhs then
                    code_lines[#code_lines+1] = string.format("; STREAM >> : %s >> %s", lhs, rhs)
                    code_lines[#code_lines+1] = string.format("memcpy %s, %s ; copy", rhs, lhs)
                    needs_memcpy = true
                else
                    -- member operations
                    local base, member, expr = line:match("^([%w_%[%]%d]+)%s*%-%>%s*([%w_]+)%s*=%s*(.-)%s*;")
                    if not base then base, member, expr = line:match("^([%w_%[%]%d]+)%s*%.%s*([%w_]+)%s*=%s*(.-)%s*;") end
                    if base and member and expr then
                        emit_member_write(base, member, expr, line)
                    else
                        local dest, b, m = line:match("^(%w+)%s*=%s*([%w_%[%]%d]+)%s*%-%>%s*([%w_]+)%s*;")
                        if not dest then dest, b, m = line:match("^(%w+)%s*=%s*([%w_%[%]%d]+)%s*%.%s*([%w_]+)%s*;") end
                        if dest and b and m then
                            emit_member_read(dest, b, m, line)
                        else
                            -- increment/decrement: tmp++ or tmp--
                            local v, op = line:match("^(%w+)%s*([%+%-][%+%-])%s*;")
                            if v and op then
                                code_lines[#code_lines+1] = string.format("; INCR/DECR: %s %s", v, op)
                                if op == "++" then code_lines[#code_lines+1] = string.format("INC DWORD[%s]", v)
                                else code_lines[#code_lines+1] = string.format("DEC DWORD[%s]", v) end
                            else
                                -- while loop (improved)
                                if line:match("^while%s*%(") then
                                    local cond = line:match("^while%s*%((.-)%)")
                                    -- we only support simple conditions like `a < 10` for now (ident op const)
                                    local a,op2,b2 = cond:match("(%w+)%s*([<>=!]+)%s*(%d+)")
                                    if a and op2 and b2 then
                                        while_count = while_count + 1
                                        local id = while_count
                                        local start_lbl = ".while"..id
                                        local end_lbl = ".end_while"..id
                                        code_lines[#code_lines+1] = string.format("; WHILE start: %s (%s) -> %s / %s", cond, a.." "..op2.." "..b2, start_lbl, end_lbl)
                                        code_lines[#code_lines+1] = start_lbl .. ":"
                                        code_lines[#code_lines+1] = string.format("MOV EAX, DWORD[%s] ; load loop variable", a)
                                        code_lines[#code_lines+1] = string.format("CMP EAX, %s ; compare for while", b2)
                                        local jmp = "JGE"
                                        if op2 == "<" then jmp = "JGE"
                                        elseif op2 == ">" then jmp = "JLE"
                                        elseif op2 == "==" then jmp = "JNE"
                                        elseif op2 == "<=" then jmp = "JG"
                                        elseif op2 == ">=" then jmp = "JL"
                                        elseif op2 == "!=" then jmp = "JE"
                                        end
                                        code_lines[#code_lines+1] = string.format("%s %s ; if condition false jump to end", jmp, end_lbl)

                                        -- Now we need to capture body robustly, considering nested braces.
                                        -- Find the matching closing brace by tracking brace depth.
                                        -- Find the position of the opening brace: it might be on this line or next lines.
                                        local open_pos = nil
                                        if line:match("{") then
                                            open_pos = i
                                        else
                                            -- look ahead for opening brace
                                            local p = i + 1
                                            while p <= #lines do
                                                if trim(lines[p]):match("^%{") or trim(lines[p]):find("{") then
                                                    open_pos = p; break
                                                end
                                                -- skip blank/comment lines
                                                p = p + 1
                                            end
                                        end
                                        if not open_pos then
                                            code_lines[#code_lines+1] = string.format("; malformed while (no '{' found) for: %s", line)
                                        else
                                            -- start scanning from the line that contains the opening brace
                                            local depth = 0
                                            local p = open_pos
                                            local body_start = nil
                                            local body_end = nil
                                            while p <= #lines do
                                                local scan = lines[p]
                                                -- count { and } in this line
                                                for ch in scan:gmatch(".") do
                                                    if ch == "{" then
                                                        depth = depth + 1
                                                        if not body_start then body_start = p end
                                                    elseif ch == "}" then
                                                        depth = depth - 1
                                                        if depth == 0 then body_end = p; break end
                                                    end
                                                end
                                                if body_end then break end
                                                p = p + 1
                                            end
                                            if not body_end then
                                                code_lines[#code_lines+1] = string.format("JMP %s; malformed while (no matching '}') for: %s", start_lbl, line)
                                            else
                                                -- Emit body lines by recursively processing those lines
                                                -- For simplicity, we will translate only simple patterns inside the while (increments, member writes) like before,
                                                -- but we will preserve the original source as comments and ensure labels are correct.
                                                for q = body_start + 1, body_end - 1 do
                                                    local inner = trim(lines[q])
                                                    if inner ~= "" then
                                                        -- reuse the same handling we have above for inner lines (limited)
                                                        -- handle ++/-- in body
                                                        local vv, oo = inner:match("^(%w+)%s*([%+%-][%+%-])%s*;")
                                                        if vv and oo then
                                                            code_lines[#code_lines+1] = string.format("; WHILE-BODY: %s", inner)
                                                            if oo == "++" then code_lines[#code_lines+1] = string.format("INC DWORD[%s]", vv)
                                                            else code_lines[#code_lines+1] = string.format("DEC DWORD[%s]", vv) end
                                                        else
                                                            -- member write/read inside while
                                                            local bbase, bmem, bexpr = inner:match("^([%w_%[%]%d]+)%s*%-%>%s*([%w_]+)%s*=%s*(.-)%s*;")
                                                            if not bbase then bbase, bmem, bexpr = inner:match("^([%w_%[%]%d]+)%s*%.%s*([%w_]+)%s*=%s*(.-)%s*;") end
                                                            if bbase and bmem and bexpr then
                                                                emit_member_write(bbase, bmem, bexpr, inner)
                                                            else
                                                                local dd, bb, mm = inner:match("^(%w+)%s*=%s*([%w_%[%]%d]+)%s*%-%>%s*([%w_]+)%s*;")
                                                                if not dd then dd, bb, mm = inner:match("^(%w+)%s*=%s*([%w_%[%]%d]+)%s*%.%s*([%w_]+)%s*;") end
                                                                if dd and bb and mm then
                                                                    emit_member_read(dd, bb, mm, inner)
                                                                else
                                                                    code_lines[#code_lines+1] = string.format("; WHILE-BODY unhandled: %s", inner)
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
                                                -- after body emitted, add jump back and end label
                                                code_lines[#code_lines+1] = string.format("; end of while body, jump back to %s", start_lbl)
                                                code_lines[#code_lines+1] = "JMP " .. start_lbl
                                                code_lines[#code_lines+1] = end_lbl .. ":"
                                                -- advance i to the end of the while block
                                                i = body_end
                                            end
                                        end
                                    end
                                else
                                    -- other unhandled
                                    if line:match("%S") then code_lines[#code_lines+1] = "; unhandled: " .. line end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    ::continue_loop::
    i = i + 1
end

-- finalize - produce output text
local out = {}
out[#out+1] = "BITS " .. tostring(bits)
out[#out+1] = ""
out[#out+1] = "; DEFINE / STRUCT SECTION"
out[#out+1] = ""

-- emit struct struc and equ offsets
for sname, sdef in pairs(struct_defs) do
    out[#out+1] = string.format("struc %s", sname)
    for _,m in ipairs(sdef.members) do
        local resdir = (m.size==2 and "resw") or (m.size==4 and "resd") or (m.size==1 and "resb") or "resd"
        out[#out+1] = string.format("    .%s %s 1", m.name, resdir)
    end
    out[#out+1] = "endstruc"
    out[#out+1] = ""
    -- emit equ for members
    for _,m in ipairs(sdef.members) do
        out[#out+1] = string.format("%s.%s equ %d", sname, m.name, m.offset)
    end
    out[#out+1] = ""
end

-- if memcpy needed
if needs_memcpy then out[#out+1] = '%include "memcpy.s"\n' end

out[#out+1] = "; CODE SECTION"
out[#out+1] = "codestart:"
out[#out+1] = ""

for _,ln in ipairs(code_lines) do out[#out+1] = ln end

out[#out+1] = ""
out[#out+1] = "; DATA SECTION"
out[#out+1] = ""

-- emit instance istruc blocks first (so they exist in data section)
for name,info in pairs(data_entries) do
    if info.kind == "istruc" then
        local stype = info.istruc_type
        out[#out+1] = string.format("%s: istruc %s", name, stype)
        for _,m in ipairs(struct_defs[stype].members) do
            local directive = (m.size==2 and "DW") or (m.size==4 and "DD") or (m.size==1 and "DB") or "DD"
            out[#out+1] = string.format("    at %s.%s, %s 0", stype, m.name, directive)
        end
        out[#out+1] = "iend"
        out[#out+1] = ""
    end
end

-- emit arrays (struct arrays and primitive arrays)
for name,info in pairs(data_entries) do
    if info.kind == "array" then
        local total = info.size
        out[#out+1] = string.format("%s: times %d db 0 ; array of structs %s (total bytes)", name, total, info.elem)
    elseif info.kind == "array_primitive" then
        local total = info.size
        local dir = info.dir or "db"
        out[#out+1] = string.format("%s: times %d %s ; primitive array", name, total, dir)
    end
end

-- emit vars
for name,info in pairs(data_entries) do
    if info.kind == "var" then
        local dir = info.dir or "dd"
        if info.init then
            out[#out+1] = string.format("%s: %s %s", name, dir, info.init)
        else
            out[#out+1] = string.format("%s: %s 0", name, dir)
        end
    end
end

-- ensure __varret
if not data_entries["__varret"] then out[#out+1] = "__varret: dd 0" end

-- write
local fh = io.open(outfile,"w")
fh:write(table.concat(out,"\n"))
fh:close()
print("Wrote", outfile)

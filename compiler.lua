-- gr2nasm.lua
-- GR -> flat NASM .s generator (single-file working prototype)
-- Usage: lua gr2nasm.lua [input.gr] > output.s
-- If no arg given, will try "sample.gr" in cwd.

local arg = arg or {}
local infile = arg[1] or "sample.gr"

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local src = read_file(infile)
if not src then
  io.stderr:write("Input file not found: " .. infile .. "\n")
  os.exit(1)
end

-- Preprocess: handle #bits, #warning, #log, #error
local bits = 64
for line in src:gmatch("([^\n]*)\n?") do
  local t = line:match("^%s*(.-)%s*$")
  if t:match("^#bits") then
    local n = t:match("#bits%s+(%d+)")
    if n then bits = tonumber(n) end
  end
  if t:match("^#warning") then
    io.write(string.format("; #warning: %s\n", t:sub(#"#warning"+1):match("^%s*(.-)%s*$")))
  end
  if t:match("^#log") then
    io.write(string.format("; #log: %s\n", t:sub(#"#log"+1):match("^%s*(.-)%s*$")))
  end
  if t:match("^#error") then
    io.stderr:write("[#error] " .. t:sub(#"#error"+1):match("^%s*(.-)%s*$") .. "\n")
    os.exit(2)
  end
end

-- Helper: find functions by scanning for "type name(params) { ... }" and matching braces
local funcs = {}
do
  local i = 1
  local len = #src
  local func_hdr_pat = "%s*([A-Za-z_][%w_]*)%s+([A-Za-z_][%w_]*)%s*%((.-)%)%s*{"
  while i <= len do
    local s, e, rettype, name, params = src:find(func_hdr_pat, i)
    if not s then break end
    -- find matching closing brace
    local depth = 1
    local j = e + 1
    while j <= len and depth > 0 do
      local c = src:sub(j,j)
      if c == "{" then depth = depth + 1
      elseif c == "}" then depth = depth - 1 end
      j = j + 1
    end
    local body = src:sub(e+1, j-2)
    table.insert(funcs, {rettype=rettype, name=name, params=params, body=body})
    i = j
  end
end

-- Top-level statements: detect stream literal patterns and global arrays
local top_streams = {} -- {ident, literal}
local top_globals = {} -- {ty, size, name}
for line in src:gmatch("([^\n]*)\n?") do
  local t = line:match("^%s*(.-)%s*$")
  if t ~= "" then
    local ident, lit = t:match('([A-Za-z_][%w_]*)%s*<<%s*"(.-)"%s*;')
    if ident and lit then
      table.insert(top_streams, {ident=ident, lit=lit})
    end
    local ty, size, name = t:match('([A-Za-z0-9_]+)%s*%[%s*(%d+)%s*%]%s*([A-Za-z_][%w_]*)%s*;?')
    if ty and size and name then
      table.insert(top_globals, {ty=ty, size=tonumber(size), name=name})
    end
  end
end

-- Data emission: unique string literals
local data_labels = {}
local data_values = {} -- label -> raw string
local function add_data_literal(s)
  -- reuse identical literal
  for k,v in ipairs(data_values) do
    if v == s then
      return data_labels[k]
    end
  end
  local label = string.format("_gr_str_%d", #data_values)
  table.insert(data_labels, label)
  table.insert(data_values, s)
  return label
end

for _,st in ipairs(top_streams) do
  add_data_literal(st.lit)
end

-- Arg registers mapping (SysV-like for 64-bit); for smaller bits we just comment different regs
local arg_regs_64 = {"rdi","rsi","rdx","rcx","r8","r9"}
local arg_regs_32 = {"edi","esi","edx","ecx","r8d","r9d"} -- note: r8d/r9d are not classic 32-bit, but unused unless #bits==64
local regs = arg_regs_64
if bits == 32 then regs = arg_regs_32 end

-- Utility functions for simple expression recognition
local function trim(s) return (s:gsub("^%s*(.-)%s*$","%1")) end
local function is_number(s) return s:match("^%d+$") end

-- Very small expression emitter into asm lines (limited to literals, vars, binops, calls)
local function emit_expr(expr, local_offsets, out, target_reg)
  target_reg = target_reg or "rax"
  expr = trim(expr)
  -- function call: name(arg,arg)
  local fname, args = expr:match("^([A-Za-z_][%w_]*)%s*%((.*)%)$")
  if fname then
    local arglist = {}
    if args and args ~= "" then
      for a in args:gmatch("([^,]+)") do table.insert(arglist, trim(a)) end
    end
    for i,a in ipairs(arglist) do
      if i <= #regs then
        if is_number(a) then
          table.insert(out, string.format("    mov %s, %s ; arg %d literal", regs[i], a, i-1))
        else
          local off = local_offsets[a]
          if off then
            table.insert(out, string.format("    mov %s, qword [rbp - %d] ; arg %d from local %s", regs[i], off, i-1, a))
          else
            table.insert(out, string.format("    ; TODO: unknown arg %s (call)", a))
          end
        end
      else
        table.insert(out, "    ; TODO: push extra arg (not implemented)")
      end
    end
    table.insert(out, string.format("    call %s", fname))
    if target_reg ~= "rax" then
      table.insert(out, string.format("    mov %s, rax", target_reg))
    end
    return
  end

  -- binary op a + b
  local a, op, b = expr:match("^([A-Za-z_][%w_]*%d*|%d+)%s*([+%-%*/])%s*([A-Za-z_][%w_]*%d*|%d+)$")
  if a and op and b then
    if is_number(a) then
      table.insert(out, string.format("    mov %s, %s", target_reg, a))
    else
      local off = local_offsets[a]
      if off then
        table.insert(out, string.format("    mov %s, qword [rbp - %d]", target_reg, off))
      else
        table.insert(out, string.format("    ; TODO: unknown identifier %s", a))
      end
    end
    if is_number(b) then
      if op == "+" then table.insert(out, string.format("    add %s, %s", target_reg, b))
      elseif op == "-" then table.insert(out, string.format("    sub %s, %s", target_reg, b))
      elseif op == "*" then table.insert(out, string.format("    imul %s, %s", target_reg, b))
      elseif op == "/" then table.insert(out, "    ; TODO: integer division sequence (not implemented)") end
    else
      local offb = local_offsets[b]
      if offb then
        table.insert(out, string.format("    mov rcx, qword [rbp - %d]", offb))
        if op == "+" then table.insert(out, string.format("    add %s, rcx", target_reg))
        elseif op == "-" then table.insert(out, string.format("    sub %s, rcx", target_reg))
        elseif op == "*" then table.insert(out, string.format("    imul %s, rcx", target_reg))
        elseif op == "/" then table.insert(out, "    ; TODO: division by reg (not implemented)") end
      else
        table.insert(out, string.format("    ; TODO: unknown identifier %s", b))
      end
    end
    return
  end

  -- literal or var
  if is_number(expr) then
    table.insert(out, string.format("    mov %s, %s", target_reg, expr))
    return
  end
  if local_offsets[expr] then
    table.insert(out, string.format("    mov %s, qword [rbp - %d]", target_reg, local_offsets[expr]))
    return
  end
  table.insert(out, string.format("    ; TODO: unknown expr `%s`", expr))
end

-- Codegen
local out = {}
table.insert(out, string.format("; GR -> NASM .s generated (bits=%d)", bits))
table.insert(out, "; Code (top)")
table.insert(out, "")

-- Emit a note about required helper symbols (like gr_print_string)
table.insert(out, "; NOTE: stream ops call `gr_print_string` (provide implementation in your OS/runtime)")
table.insert(out, "")

-- For each function, generate assembly
for _, f in ipairs(funcs) do
  local name = f.name
  local params_raw = f.params
  local params = {}
  local vararg = false
  for p in params_raw:gmatch("([^,]+)") do
    p = trim(p)
    if p ~= "" then
      if p == "..." then vararg = true else
        local nm = p:match("%S+$") -- last token is name
        table.insert(params, nm)
      end
    end
  end

  table.insert(out, string.format("; --- function %s ---", name))
  if vararg then
    table.insert(out, string.format("%s: jmp %s_main", name, name))
    table.insert(out, string.format(".__vararg_%s: ; vararg area (compiler could place data here)", name))
    table.insert(out, string.format("    ; (vararg metadata placeholder)"))
    table.insert(out, string.format("%s_main:", name))
  else
    table.insert(out, string.format("%s:", name))
  end

  -- prologue
  table.insert(out, "    push rbp")
  table.insert(out, "    mov rbp, rsp")

  -- detect local uint64 in body and allocate
  local local_offsets = {}
  local next_off = 8
  for decl in f.body:gmatch("uint64%s+([A-Za-z_][%w_]*)%s*=%s*[^;]+;") do
    local_offsets[decl] = next_off
    next_off = next_off + 8
  end
  if next_off > 8 then
    table.insert(out, string.format("    sub rsp, %d ; allocate locals", next_off))
  end

  -- process body line by line
  for line in f.body:gmatch("([^\n]*)\n?") do
    local s = trim(line)
    if s ~= "" then
      table.insert(out, string.format("    ; src: %s", s))
      -- inline asm
      local asm_text = s:match('^asm%(%s*"([^"]-)"%s*%)%s*;?$')
      if asm_text then
        for asmline in asm_text:gmatch("([^\n]*)\n?") do
          if asmline ~= "" then table.insert(out, "    " .. asmline .. " ; inline asm") end
        end
      else
        -- uint64 decl + init
        local vname, expr = s:match("^uint64%s+([A-Za-z_][%w_]*)%s*=%s*(.-)%s*;?$")
        if vname and expr then
          emit_expr(expr, local_offsets, out, "rax")
          local off = local_offsets[vname]
          if off then table.insert(out, string.format("    mov qword [rbp - %d], rax ; store %s", off, vname))
          else table.insert(out, string.format("    ; INTERNAL: no offset for %s", vname)) end
        else
          -- return
          local rexpr = s:match("^return%s+(.+)%s*;?$")
          if rexpr then
            emit_expr(rexpr, local_offsets, out, "rax")
            if next_off > 8 then table.insert(out, string.format("    add rsp, %d ; free locals", next_off)) end
            table.insert(out, "    pop rbp")
            table.insert(out, "    ret")
          else
            -- bare call statement
            local callname, callargs = s:match("^([A-Za-z_][%w_]*)%s*%((.*)%)%s*;?$")
            if callname then
              local args_list = {}
              if callargs and callargs ~= "" then
                for a in callargs:gmatch("([^,]+)") do table.insert(args_list, trim(a)) end
              end
              for i,a in ipairs(args_list) do
                if i <= #regs then
                  if is_number(a) then
                    table.insert(out, string.format("    mov %s, %s", regs[i], a))
                  else
                    local off = local_offsets[a]
                    if off then
                      table.insert(out, string.format("    mov %s, qword [rbp - %d] ; arg from local %s", regs[i], off, a))
                    else
                      table.insert(out, string.format("    ; TODO: unknown arg %s", a))
                    end
                  end
                else
                  table.insert(out, "    ; TODO: push extra arg (not implemented)")
                end
              end
              table.insert(out, string.format("    call %s", callname))
            else
              table.insert(out, string.format("    ; UNHANDLED: %s", s))
            end
          end
        end
      end
    end
  end

  -- if function had no explicit return, epilogue
  if not f.body:match("return%s+") then
    if next_off > 8 then table.insert(out, string.format("    add rsp, %d ; free locals (end)", next_off)) end
    table.insert(out, "    pop rbp")
    table.insert(out, "    ret")
  end

  table.insert(out, "")
end

-- Emit auto helper functions for stream literals (calls gr_print_string with address in first arg)
for i,lit in ipairs(data_values) do
  local lab = data_labels[i]
  local func_label = string.format("_gr_emit_%d", i)
  table.insert(out, string.format("; --- auto emit for stream literal %d ---", i-1))
  table.insert(out, func_label .. ":")
  table.insert(out, "    push rbp")
  table.insert(out, "    mov rbp, rsp")
  table.insert(out, string.format("    lea rdi, [%s] ; address of literal", lab))
  table.insert(out, "    call gr_print_string  ; user-provided print routine")
  table.insert(out, "    pop rbp")
  table.insert(out, "    ret")
  table.insert(out, "")
end

-- Bottom: data
table.insert(out, "; Data (bottom)")
for i,lit in ipairs(data_values) do
  local lab = data_labels[i]
  -- escape backslashes and quotes for db "..."
  local esc = lit:gsub("\\", "\\\\"):gsub('"', '\\"')
  table.insert(out, string.format('%s: db "%s", 0', lab, esc))
end

-- Output final assembly to stdout
for _,line in ipairs(out) do
  io.write(line, "\n")
end

-- EOF

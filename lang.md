# GR Language Documentation

## Introduction
**GR** is a low-level, high-performance programming language designed to produce flat binary code that requires no runtime. Its philosophy is simple: **GRLang → direct assembly translation**.

It allows precise memory control, inline assembly, and fast execution, making it ideal for OS kernels, bootloaders, and bare-metal development.

---

## Hello World Example
```gr
#bits 64 // bits 64/32/16 supported
#include <memory.gr>

memcpy64(0xB8000, "Hello, World!");
```

---

## Data Types
| Type       | Size           | Notes                          |
|------------|----------------|--------------------------------|
| `uint8`    | 1 byte         | Unsigned integer               |
| `uint16`   | 2 bytes        | Unsigned integer               |
| `uint32`   | 4 bytes        | Unsigned integer               |
| `uint64`   | 8 bytes        | Unsigned integer               |
| `int8`     | 1 byte         | Signed integer                 |
| `int16`    | 2 bytes        | Signed integer                 |
| `int32`    | 4 bytes        | Signed integer                 |
| `int64`    | 8 bytes        | Signed integer                 |
| `float32`  | 4 bytes        | Single-precision float         |
| `float64`  | 8 bytes        | Double-precision float         |
| `double`   | alias of float64 |                              |
| `float`    | alias of float32 |                              |
| `bool`     | 1 byte         | `true` / `false`               |
| `char`     | 1 byte         | ASCII character                |
| `void`     | 0 bytes        | No value                       |
| `type[N]`  | N × type       | Fixed size only, no multi-dimensions; null terminated arrays |

---

## Operators

### Arithmetic
```gr
+ - * / ** ++ -- += -= *= /= &= !!= ~= |= >>= <<=
```

### Comparison
```gr
== != < > <= >=
```

### Logical
```gr
&& || ! ^^
```

### Bitwise
```gr
&&& | !! ^ >> <<
```

**Notes:**
- `%ptr` → dereference a pointer
- `&var` → makes a pointer

---

## Control Flow

### If / Else
```gr
if (val op val) {
    // code
} else {
    // code
}
```
- No `elseif`, chain multiple `if/else` blocks.

### Switch / Case
```gr
switch(value) {
    case(3) {}
    case(4) {}
}
```

### Loops
```gr
while (val op val) {
    break;
}
```
- No `for` loops.
- Standard `break` supported.

---

## Functions
```gr
uint64 ExampleAddFunction(uint64 a, uint64 b) {
    a += b;
    return a;
}
```
- Return types are supported.
- Inline assembly is supported via `asm("...")`.

---

## Pointers
```gr
uint64 value = 0x9588;
uint64 pointer = &value;
uint64 valofptr = %pointer; // dereference
```

---

## Structs
```gr
struct Vec3 {
    double x;
    double y;
    double z;
}

Vec3 someval;
someval->x; // access the x using C like syntax, it's the same as a someval.x basically, not an offset struct thing
```

- Structs are supported.

---

## Arrays
```gr
uint64[64] arrayofuints; // fixed-size arrays only, ommiting it = error
```
- No multi-dimensional arrays.
- Omitting the size throws an error.

---

## Preprocessor
```gr
#include <>      // include a standard library
#include ""      // include a local library

#ifdef VAR
#ifndef VAR
#define VAR
#undef VAR
#else
#endif

#bits 16/32/64
```

---

## Special Features
- Inline assembly: `asm("mov rax, 6");`
- `%var` → dereference pointer
- `&var` → reference a variable

---

## Standard Library

### math.gr
```gr
float32 sqrt32(float32 x);
float64 sqrt64(float64 x);
uint64 abs(int64 x);
uint64 floor32(float32 x);
uint64 floor64(float64 x);
uint64 ceil32(float32 x);
uint64 ceil64(float64 x);
uint64 hugeuint;
int64 hugeint;
float64 huge64;
float32 huge32;
uint64 randint(uint64 n, uint64 m);
void randseed(uint64 data);
```

### string.gr
```gr
uint64 arrlen64(uint64 array_ptr); // strings are char arrays
uint32 arrlen32(uint32 array_ptr); // strings are char arrays
uint16 arrlen16(uint16 array_ptr); // strings are char arrays
```

### assembly.gr
```gr
void push64(uint64 value);
void push32(uint32 value);
void push16(uint16 value);
void push8(uint8 value);
void pushptr64(uint64 addr_ptr);
void pushptr32(uint32 addr_ptr);
void pushptr16(uint16 addr_ptr);
uint64 pop64();
uint32 pop32();
uint16 pop16();
uint8 pop8();
void outb(uint8 port, uint8 value);
uint8 inb(uint8 port);
```

### memory.gr
```gr
void memcpy64(uint64 destination_ptr, uint64 source_ptr, uint64 size);
void memcpy32(uint32 destination_ptr, uint32 source_ptr, uint32 size);
void memcpy16(uint16 destination_ptr, uint16 source_ptr, uint16 size);
```
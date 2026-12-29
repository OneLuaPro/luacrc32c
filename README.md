# luacrc32c

Fast CRC-32C checksums for Lua. `luacrc32c` calculates them for strings and for tables of integers. It uses Google's library [crc32c](https://github.com/google/crc32c), which calculates with special instructions of the CPU and reaches several gigabytes per second. `luacrc32c` is available for Windows and is part of [OneLuaPro](https://github.com/OneLuaPro).

```lua
local luacrc32c = require "luacrc32c"

local crc = luacrc32c.value("The quick brown fox jumps over the lazy dog.")
print(string.format("0x%08x", crc))      -- 0x190097b3
```

CRC-32C is the checksum of iSCSI ([RFC 3720](https://www.rfc-editor.org/rfc/rfc3720.html#section-12.1)). G. Castagnoli, S. Braeuer and M. Herrmann introduced its polynomial. It is also known as CRC-32/ISCSI, CRC-32/BASE91-C, CRC-32/CASTAGNOLI and CRC-32/INTERLAKEN.

> CRC-32C is not the CRC-32 of ZIP, PNG and Ethernet (IEEE 802.3). Both have 32 bits, but the results differ. The package [lua-zlib](https://github.com/OneLuaPro/lua-zlib), which is also part of OneLuaPro, calculates the CRC-32 of IEEE 802.3: `require "zlib".crc32()("some text")`.

## Functions

### value(string)

Calculates the checksum of a string. The string can contain any bytes.

### value(elemSize, dataTable)

Calculates the checksum of a table of integers.

| Parameter   | Meaning                                                      |
| ----------- | ------------------------------------------------------------ |
| `elemSize`  | Number of bytes for each integer: 1, 2, 4 or 8               |
| `dataTable` | List of integers with the indices 1, 2, 3 and so on, without gaps |

The integers are processed in the order of their indices and in **little-endian** byte order. [Checksums of numbers](#checksums-of-numbers) explains why `elemSize` is necessary.

### extend(string, prevCrc)

Continues a checksum with a string. `prevCrc` is the checksum of the data before it. This way large data can be processed in parts, the result is the same as in one piece.

### extend(elemSize, dataTable, prevCrc)

Continues a checksum with a table of integers.

### Results

All functions return two values:

| Result   | Success                                 | Failure                       |
| -------- | --------------------------------------- | ----------------------------- |
| `crc`    | the checksum, an integer from 0 to 0xffffffff | `nil`                   |
| `errmsg` | `nil`                                   | the [reason](#errors) as text |

### _VERSION

The version of the module as text, for example `luacrc32c 1.1.0`.

## Errors

| Message                                        | Meaning                                    |
| ---------------------------------------------- | ------------------------------------------ |
| `elemSize is not 1, 2, 4, or 8`                | Other sizes are not possible.              |
| `Table value exceeds selected 2 byte elemSize.` | A number needs more bytes than `elemSize`. |
| `Table value is not an Integer.`               | The table contains something else than integers. Floats like `2.0` are not accepted either. |
| `Table has no value at index 2.`               | The list has a gap.                        |
| `Table key is not an Integer.`                 | The table is not a list, it has other keys. |
| `Table key is not greater than zero.`          | The table has an index below 1.            |
| `CRC value is not an Integer.`                 | `prevCrc` is a float.                      |
| `CRC value is out of range.`                   | `prevCrc` is not between 0 and 0xffffffff. |

Wrong types and a wrong number of arguments are mistakes in the script and raise a Lua error.

## Checksums of numbers

Lua does not know integers of a fixed width like `int32_t` or `uint16_t`, its integers always have 64 bits. The number `255` is `0xff` as one byte, but `0x00000000000000ff` as a Lua integer. The checksums of the two differ, because a checksum is calculated from bytes and not from numbers.

That is why `luacrc32c` needs `elemSize`, the width of the numbers in the original data. Each number must fit into it, either as a signed or as an unsigned integer:

| `elemSize` | Smallest number        | Largest number        |
| ---------- | ---------------------- | --------------------- |
| 1          | -128                   | 255                   |
| 2          | -32768                 | 65535                 |
| 4          | -2147483648            | 4294967295            |
| 8          | `math.mininteger`      | `math.maxinteger`     |

A negative number and the unsigned number with the same bits have the same checksum, for example `-1` and `255` with `elemSize` 1.

For data with numbers of different widths, floats or big-endian byte order, `string.pack()` creates a string with exactly the bytes that are needed:

```lua
local luacrc32c = require "luacrc32c"

-- uint16_t and float, both big-endian
local crc = luacrc32c.value(string.pack(">I2 f", 0x1234, 1.5))
print(string.format("0x%08x", crc))      -- 0xa5220f43
```

## Examples

This command of the iSCSI protocol is a test case of [RFC 3720](https://www.rfc-editor.org/rfc/rfc3720.html#appendix-B.4):

```
Byte:        0  1  2  3
   0:       01 c0 00 00
   4:       00 00 00 00
   8:       00 00 00 00
  12:       00 00 00 00
  16:       14 00 00 00
  20:       00 00 04 00
  24:       00 00 00 14
  28:       00 00 00 18
  32:       28 00 00 00
  36:       00 00 00 00
  40:       02 00 00 00
  44:       00 00 00 00

CRC:       56 3a 96 d9
```

As a table of 4 byte integers:

```lua
local luacrc32c = require "luacrc32c"

local data = { 0xc001, 0, 0, 0, 0x14, 0x040000, 0x14000000, 0x18000000,
               0x28, 0, 0x02, 0 }
print(string.format("0x%08x", (luacrc32c.value(4, data))))   -- 0xd9963a56

-- 0xc001 does not fit into one byte
print(luacrc32c.value(1, data))
-- nil     Table value exceeds selected 1 byte elemSize.
```

The checksum of a file, which is read in parts of 1 MB:

```lua
local luacrc32c = require "luacrc32c"

local function fileCrc(name)
   local file <close> = assert(io.open(name, "rb"))
   local crc = 0
   for part in file:lines(1024 * 1024) do
      crc = luacrc32c.extend(part, crc)
   end
   return crc
end

print(string.format("0x%08x", fileCrc("README.md")))
```

The website [crccalc.com](https://crccalc.com/) calculates checksums to compare with, there CRC-32C is called CRC-32/ISCSI.

## Changes in version 1.1.0

- The elements of a table are always processed in the order of their indices. Earlier versions could return a wrong checksum if the table had not been filled in this order.
- A gap in the table is an error. Earlier versions skipped it.
- `extend()` returns `nil` and a message if `prevCrc` is not an integer from 0 to 0xffffffff. Larger and negative numbers were cut to 32 bits before.

## Tests

`luacrc32c_test.lua` is in the same directory as this manual, and in `test` in the [repository](https://github.com/OneLuaPro/luacrc32c):

```
lua luacrc32c_test.lua
```

## License

`luacrc32c` is covered by the [MIT license](https://github.com/OneLuaPro/luacrc32c/blob/master/LICENSE.txt).

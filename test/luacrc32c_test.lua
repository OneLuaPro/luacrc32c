-- Tests of luacrc32c:
--   lua luacrc32c_test.lua
-- The exit code is 1 if a test fails.

local luacrc32c = require "luacrc32c"

local passed, failed = 0, 0

local function report(ok, name, detail)
   print(("%-6s %-44s %s"):format(ok and "ok" or "FAILED", name, detail or ""))
   if ok then passed = passed + 1 else failed = failed + 1 end
end

local function show(value)
   return math.type(value) == "integer" and ("0x%08x"):format(value)
      or tostring(value)
end

-- The call has to return this checksum and no message.
local function gives(name, expected, func, ...)
   local success, crc, err = pcall(func, ...)
   report(success and crc == expected and err == nil, name,
          show(crc) .. (err and " " .. err or ""))
end

-- The call has to return nil and this message.
local function fails(name, message, func, ...)
   local success, crc, err = pcall(func, ...)
   report(success and crc == nil and err == message, name,
          show(crc) .. " " .. tostring(err))
end

-- The call has to raise a Lua error with this text.
local function raises(name, text, func, ...)
   local success, err = pcall(func, ...)
   report(not success and tostring(err):find(text, 1, true) ~= nil, name,
          success and "no error" or tostring(err))
end

-- CRC-32C in plain Lua, bit by bit, to compare with.
local function reference(data, crc)
   crc = (crc or 0) ~ 0xffffffff
   for i = 1, #data do
      crc = crc ~ data:byte(i)
      for _ = 1, 8 do
         crc = (crc >> 1) ~ (0x82f63b78 & -(crc & 1))
      end
   end
   return crc ~ 0xffffffff
end

local function filled(count, value)
   local list = {}
   for i = 1, count do list[i] = value end
   return list
end

local value, extend = luacrc32c.value, luacrc32c.extend

report(tostring(luacrc32c._VERSION):find("^luacrc32c %d+%.%d+%.%d+$") ~= nil,
       "version", luacrc32c._VERSION)

-- Test vectors of RFC 3720, section B.4
-- (https://www.rfc-editor.org/rfc/rfc3720.html#appendix-B.4)
for _, size in ipairs { 1, 2, 4, 8 } do
   gives("32 bytes of zeroes, elemSize " .. size, 0x8a9136aa,
         value, size, filled(32 // size, 0))
   gives("32 bytes of ones, elemSize " .. size, 0x62a8ab43,
         value, size, filled(32 // size, size == 8 and -1 or (1 << 8 * size) - 1))
   gives("32 bytes of ones as -1, elemSize " .. size, 0x62a8ab43,
         value, size, filled(32 // size, -1))
end
local up, down = {}, {}
for i = 1, 32 do up[i], down[i] = i - 1, 32 - i end
gives("32 bytes incrementing", 0x46dd794e, value, 1, up)
gives("32 bytes decrementing", 0x113fdb5c, value, 1, down)

-- An iSCSI SCSI Read (10) Command PDU
local first = { 0xc001, 0, 0, 0, 0x14, 0x040000 }
local second = { 0x14000000, 0x18000000, 0x28, 0, 0x02, 0 }
gives("iSCSI command in two parts", 0xd9963a56,
      extend, 4, second, (value(4, first)))

-- Strings
local text = "The quick brown fox jumps over the lazy dog."
gives("check value of CRC-32C", 0xe3069283, value, "123456789")
gives("empty string", 0, value, "")
gives("string", 0x190097b3, value, text)
gives("string in two parts", 0x190097b3,
      extend, text:sub(24), (value(text:sub(1, 23))))
gives("string with NUL byte", reference("a\0b"), value, "a\0b")

-- The order in which a table was filled must not matter.
gives("explicit keys in any order", reference("\1\2\3"),
      value, 1, { [3] = 3, [1] = 1, [2] = 2 })
do
   local wrong = 0
   for count = 1, 200 do
      local bytes, backwards = {}, {}
      for i = 1, count do bytes[i] = i * 7 % 251 end
      for i = count, 1, -1 do backwards[i] = bytes[i] end
      if value(1, backwards) ~= reference(string.char(table.unpack(bytes))) then
         wrong = wrong + 1
      end
   end
   report(wrong == 0, "200 tables filled backwards", wrong .. " wrong")
end

-- Tables of all lengths and sizes against string.pack() and plain Lua
for _, size in ipairs { 1, 2, 4, 8 } do
   local wrong = 0
   for _, count in ipairs { 0, 1, 2, 3, 127, 128, 129, 255, 256, 257, 511, 512,
                            513, 1023, 1024, 1025, 2049 } do
      local numbers, packed = {}, {}
      for i = 1, count do
         local bytes = {}
         for n = 1, size do bytes[n] = math.random(0, 255) end
         packed[i] = string.char(table.unpack(bytes))
         numbers[i] = string.unpack((i % 2 == 0 and "<I" or "<i") .. size,
                                    packed[i])
      end
      local start = math.random(0, 0xffffffff)
      local data = table.concat(packed)
      if value(size, numbers) ~= reference(data)
         or extend(size, numbers, start) ~= reference(data, start)
         or extend(data, start) ~= reference(data, start) then
         wrong = wrong + 1
      end
   end
   report(wrong == 0, "random tables, elemSize " .. size, wrong .. " wrong")
end

-- Smallest and largest numbers of each size
for _, size in ipairs { 1, 2, 4 } do
   local largest, smallest = (1 << 8 * size) - 1, -(1 << 8 * size - 1)
   local message = ("Table value exceeds selected %d byte elemSize."):format(size)
   gives(size .. " byte, largest number", reference(("\xff"):rep(size)),
         value, size, { largest })
   gives(size .. " byte, smallest number",
         reference(("\0"):rep(size - 1) .. "\x80"), value, size, { smallest })
   fails(size .. " byte, too large", message, value, size, { largest + 1 })
   fails(size .. " byte, too small", message, value, size, { smallest - 1 })
end
gives("8 byte, largest number", reference(("\xff"):rep(7) .. "\x7f"),
      value, 8, { math.maxinteger })
gives("8 byte, smallest number", reference(("\0"):rep(7) .. "\x80"),
      value, 8, { math.mininteger })

-- Tables that are no lists of integers
gives("empty table", 0, value, 1, {})
fails("gap in the table", "Table has no value at index 2.",
      value, 1, { 1, nil, 3 })
fails("table without index 1", "Table has no value at index 1.",
      value, 1, { [2] = 1 })
fails("float as value", "Table value is not an Integer.", value, 1, { 2.0 })
fails("string as value", "Table value is not an Integer.", value, 1, { "1" })
fails("key 0", "Table key is not greater than zero.", value, 1, { [0] = 1 })
fails("string as key", "Table key is not an Integer.", value, 1, { n = 1 })
for _, size in ipairs { 0, 3, 16, -1, math.mininteger } do
   fails("elemSize " .. size, "elemSize is not 1, 2, 4, or 8",
         value, size, { 1 })
end

-- Previous CRC
gives("largest previous CRC", reference("a", 0xffffffff),
      extend, "a", 0xffffffff)
fails("previous CRC too large", "CRC value is out of range.",
      extend, "a", 1 << 32)
fails("previous CRC negative", "CRC value is out of range.",
      extend, 1, { 1 }, -1)
fails("previous CRC as float", "CRC value is not an Integer.",
      extend, "a", 1.5)
fails("previous CRC as float, table", "CRC value is not an Integer.",
      extend, 1, { 1 }, 1.0)

-- Wrong arguments
raises("value() without arguments", "Wrong signature", value)
raises("value() with a number", "Wrong signature", value, 1)
raises("extend() without CRC", "Wrong signature", extend, "a")
raises("extend() with CRC as text", "Wrong signature", extend, "a", "1")

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)

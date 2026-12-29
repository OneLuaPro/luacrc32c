/*
  --------------------------------------------------------------------------------
  MIT License

  luacrc32c - Copyright (c) 2026 Kritzel Kratzel for OneLuaPro.

  Permission is hereby granted, free of charge, to any person obtaining a copy of
  this software and associated documentation files (the "Software"), to deal in 
  the Software without restriction, including without limitation the rights to 
  use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
  the Software, and to permit persons to whom the Software is furnished to do so,
  subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all 
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.
  --------------------------------------------------------------------------------

  luacrc32c is a Lua interface for Google's CRC32C library available at
  https://github.com/google/crc32c. CRC32C is also known as:
  CRC-32/ISCSI
  CRC-32/BASE91-C
  CRC-32/CASTAGNOLI
  CRC-32/INTERLAKEN
  CRC-32C

  --------------------------------------------------------------------------------
*/

#include <lua.h>
#include <lauxlib.h>
#include <stdint.h>
#include <crc32c/crc32c.h>

// LUACRC32C_VERSION comes from project() in CMakeLists.txt
#define STRINGIFY(x) #x
#define TOSTRING(x) STRINGIFY(x)

// Bytes that are collected before they go to crc32c_extend(). Must be a
// multiple of the largest elemSize.
#define CHUNK_SIZE 1024

static int fail(lua_State *L, const char *message) {
  lua_pushnil(L);		// no result
  lua_pushstring(L, message);
  return 2;
}

static int succeed(lua_State *L, uint32_t crc) {
  lua_pushinteger(L, crc);	// CRC32
  lua_pushnil(L);		// no error message
  return 2;
}

static int crcOfString(lua_State *L, uint32_t crc) {
  size_t len;
  const char *str = lua_tolstring(L, 1, &len);
  return succeed(L, crc32c_extend(crc, (const uint8_t*)str, len));
}

// Arguments: elemSize at stack index 1, dataTable at stack index 2
static int crcOfTable(lua_State *L, uint32_t crc) {
  lua_Integer elemSize = luaL_checkinteger(L, 1);
  if (elemSize != 1 && elemSize != 2 && elemSize != 4 && elemSize != 8) {
    return fail(L, "elemSize is not 1, 2, 4, or 8");
  }

  // lua_next() visits the elements in any order, so it only checks the keys.
  lua_Integer count = 0;
  lua_pushnil(L);		// first dummy key
  while (lua_next(L, 2) != 0) {
    lua_pop(L, 1);		// pop the value, keep the key
    // natural Lua indexing requires positive integer keys
    if (!lua_isinteger(L, -1)) {
      return fail(L, "Table key is not an Integer.");
    }
    if (lua_tointeger(L, -1) < 1) {
      return fail(L, "Table key is not greater than zero.");
    }
    count++;
  }

  // Signed and unsigned numbers of elemSize bytes are both allowed. Every
  // lua_Integer fits into 8 bytes.
  lua_Integer minValue = LUA_MININTEGER;
  lua_Integer maxValue = LUA_MAXINTEGER;
  if (elemSize < 8) {
    maxValue = ((lua_Integer)1 << (8 * elemSize)) - 1;
    minValue = -((lua_Integer)1 << (8 * elemSize - 1));
  }

  uint8_t raw[CHUNK_SIZE];
  size_t used = 0;
  for (lua_Integer i = 1; i <= count; i++) {
    if (lua_rawgeti(L, 2, i) == LUA_TNIL) {
      // One of the counted keys is larger than count, so there is a gap
      lua_pushnil(L);		// no result
      lua_pushfstring(L, "Table has no value at index %I.", (LUAI_UACINT)i);
      return 2;
    }
    if (!lua_isinteger(L, -1)) {
      return fail(L, "Table value is not an Integer.");
    }
    lua_Integer v = lua_tointeger(L, -1);
    lua_pop(L, 1);
    if (v < minValue || v > maxValue) {
      lua_pushnil(L);		// no result
      lua_pushfstring(L, "Table value exceeds selected %d byte elemSize.",
		      (int)elemSize);
      return 2;
    }

    // Serialize in little-endian order, independent of the CPU
    lua_Unsigned rest = (lua_Unsigned)v;
    for (int n = 0; n < (int)elemSize; n++) {
      raw[used++] = (uint8_t)(rest & 0xff);
      rest >>= 8;
    }
    if (used == sizeof(raw)) {
      crc = crc32c_extend(crc, raw, used);
      used = 0;
    }
  }
  return succeed(L, crc32c_extend(crc, raw, used));
}

static int luacrc32c_value(lua_State *L) {
  // crc start value is always 0 here
  if (lua_gettop(L) == 2 && lua_type(L, 1) == LUA_TNUMBER
      && lua_type(L, 2) == LUA_TTABLE) {
    // ---> Signature 1: luacrc32c.value(elemSize, {dataTable})
    return crcOfTable(L, 0);
  }
  if (lua_gettop(L) == 1 && lua_type(L, 1) == LUA_TSTRING) {
    // ---> Signature 2: luacrc32c.value(string)
    return crcOfString(L, 0);
  }
  return luaL_error(L, "Wrong signature - neither (elemSize, {dataTable}) nor "
		    "(string).");
}

static int luacrc32c_extend(lua_State *L) {
  // crc start value is the last argument
  int top = lua_gettop(L);
  int isTable = top == 3 && lua_type(L, 1) == LUA_TNUMBER
    && lua_type(L, 2) == LUA_TTABLE;
  int isString = top == 2 && lua_type(L, 1) == LUA_TSTRING;
  if ((!isTable && !isString) || lua_type(L, top) != LUA_TNUMBER) {
    return luaL_error(L, "Wrong signature - neither (elemSize, {dataTable}, "
		      "crc) nor (string, crc).");
  }
  if (!lua_isinteger(L, top)) {
    return fail(L, "CRC value is not an Integer.");
  }
  lua_Integer crc = lua_tointeger(L, top);
  if (crc < 0 || crc > (lua_Integer)UINT32_MAX) {
    return fail(L, "CRC value is out of range.");
  }
  // ---> Signature 1: luacrc32c.extend(elemSize, {dataTable}, crc)
  // ---> Signature 2: luacrc32c.extend(string, crc)
  return isTable ? crcOfTable(L, (uint32_t)crc) : crcOfString(L, (uint32_t)crc);
}

static const struct luaL_Reg luacrc32c_funcs [] = {
  {"value", luacrc32c_value},
  {"extend", luacrc32c_extend},
  {NULL, NULL}
};

LUALIB_API int luaopen_luacrc32c(lua_State *L) {
  luaL_newlib(L, luacrc32c_funcs);
  lua_pushliteral(L, "luacrc32c " TOSTRING(LUACRC32C_VERSION));
  lua_setfield(L, -2, "_VERSION");
  return 1;
}

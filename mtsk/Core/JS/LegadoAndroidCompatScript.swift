//
//  LegadoAndroidCompatScript.swift
//  mtsk
//
//  Batch C Java/Rhino Packages.* compatibility shims injected alongside
//  LegadoRuleEngine's prelude and Batches A/B. Pure additions:
//  - java.util.concurrent.TimeUnit
//  - okio.ByteString
//  - okhttp3.MultipartBody (+ Builder / Part)
//  - javax.crypto.spec.PBEKeySpec
//
//  Existing shims (SecretKeySpec / IvParameterSpec / RequestBody / Request /
//  okhttp3.Headers / ...) are intentionally left untouched. MultipartBody
//  conforms to the existing __legadoRequestBody contract so RequestBuilder and
//  the native okhttp bridge keep working without changes.
//

import Foundation

enum LegadoAndroidCompatScript {
    static let androidCompatPackagesScript: String = #"""
    (function (global) {
      if (typeof Packages !== "object" || Packages === null) return;
      if (Packages.__mtskAndroidCompatInstalled) return;
      Object.defineProperty(Packages, "__mtskAndroidCompatInstalled", {
        value: true,
        enumerable: false,
        configurable: false,
        writable: false
      });

      function ensurePath(path) {
        if (typeof __ensurePackagePath === "function") return __ensurePackagePath(path);
        var parts = String(path || "").split(".");
        var cur = Packages;
        var prefix = "";
        for (var i = 0; i < parts.length; i++) {
          var part = parts[i];
          if (!part) continue;
          prefix = prefix ? prefix + "." + part : part;
          if (!cur[part] || (typeof cur[part] !== "object" && typeof cur[part] !== "function")) {
            cur[part] = { __packageName: prefix };
          }
          cur = cur[part];
        }
        return cur;
      }

      function attachIdentity(target, name) {
        if (typeof __attachLegadoPackageIdentity === "function") {
          return __attachLegadoPackageIdentity(target, name);
        }
        if (target && (typeof target === "object" || typeof target === "function")) {
          Object.defineProperty(target, "__packageName", {
            value: name, enumerable: false, configurable: true, writable: true
          });
          Object.defineProperty(target, "toString", {
            value: function () { return name; }, enumerable: false, configurable: true, writable: true
          });
        }
        return target;
      }

      function compatCharsetName(cs) {
        if (cs === undefined || cs === null) return "UTF-8";
        if (typeof cs === "object") {
          if (typeof cs.name === "function") return String(cs.name() || "UTF-8");
          if (typeof cs.name === "string") return cs.name || "UTF-8";
        }
        return String(cs || "UTF-8");
      }

      function compatSignedByte(value) {
        var n = Number(value);
        if (!isFinite(n)) return 0;
        return ((n | 0) << 24) >> 24;
      }

      function compatSignedList(input) {
        var out = [];
        if (!input) return out;
        for (var i = 0; i < input.length; i++) out.push(compatSignedByte(input[i]));
        return out;
      }

      function compatToByteArray(input, charset) {
        if (input === null || input === undefined) return [];
        if (typeof input === "string" || input instanceof String) {
          return compatSignedList(_nativeStrToBytes(String(input), compatCharsetName(charset)));
        }
        if (Array.isArray(input)
            || (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView && ArrayBuffer.isView(input))
            || (typeof input === "object" && typeof input.length === "number")) {
          var out = [];
          for (var i = 0; i < input.length; i++) out.push(compatSignedByte(input[i]));
          return out;
        }
        return [];
      }

      function compatHexLower(bytes) {
        var digits = "0123456789abcdef";
        var out = "";
        for (var i = 0; i < bytes.length; i++) {
          var b = bytes[i] & 255;
          out += digits.charAt(b >> 4) + digits.charAt(b & 15);
        }
        return out;
      }

      // ---- java.util.concurrent.TimeUnit ----
      ensurePath("java.util.concurrent");
      (function () {
        var names = ["NANOSECONDS", "MICROSECONDS", "MILLISECONDS", "SECONDS", "MINUTES", "HOURS", "DAYS"];
        var scales = [1, 1000, 1000000, 1000000000, 60000000000, 3600000000000, 86400000000000];
        var hasBigInt = typeof BigInt === "function";
        var longMax = 9223372036854775807;
        var longMin = -9223372036854775808;
        var bigMax = hasBigInt ? BigInt("9223372036854775807") : null;
        var bigMin = hasBigInt ? BigInt("-9223372036854775808") : null;

        // Conversions accept ordinary JS Numbers (Rhino passes Java long values
        // as doubles, so callers above 2^53 are already rounded by Number) and
        // BigInt inputs (computed and saturated as exact signed 64-bit values).
        // The return value stays a JS Number; results above 2^53 are rounded by
        // Number, matching ordinary script values rather than a BigInt return.
        function toLongNumber(value) {
          var n = Number(value);
          if (isNaN(n)) return 0;
          if (n === Infinity) return longMax;
          if (n === -Infinity) return longMin;
          n = n < 0 ? Math.ceil(n) : Math.floor(n);
          if (n > longMax) return longMax;
          if (n < longMin) return longMin;
          return n;
        }

        function clampBig(v) {
          if (v > bigMax) return bigMax;
          if (v < bigMin) return bigMin;
          return v;
        }

        function convertBig(big, sourceIndex, targetIndex) {
          big = clampBig(big);
          if (sourceIndex === targetIndex) return big;
          if (targetIndex < sourceIndex) {
            // Coarser -> finer multiplies and saturates at Long.MIN/MAX.
            return clampBig(big * BigInt(scales[sourceIndex] / scales[targetIndex]));
          }
          // Finer -> coarser truncates toward zero.
          return big / BigInt(scales[targetIndex] / scales[sourceIndex]);
        }

        function convert(duration, sourceIndex, targetIndex) {
          if (hasBigInt) {
            if (typeof duration === "bigint") {
              return Number(convertBig(duration, sourceIndex, targetIndex));
            }
            var n = toLongNumber(duration);
            if (sourceIndex === targetIndex) return n;
            return Number(convertBig(BigInt(n), sourceIndex, targetIndex));
          }
          var approx = toLongNumber(duration);
          if (sourceIndex === targetIndex) return approx;
          if (targetIndex < sourceIndex) {
            var factor = scales[sourceIndex] / scales[targetIndex];
            if (approx > longMax / factor) return longMax;
            if (approx < longMin / factor) return longMin;
            return approx * factor;
          }
          var divisor = scales[targetIndex] / scales[sourceIndex];
          return approx < 0 ? -Math.floor(-approx / divisor) : Math.floor(approx / divisor);
        }

        function durationMillis(duration, unitIndex) {
          var n = hasBigInt && typeof duration === "bigint"
            ? Number(clampBig(duration))
            : toLongNumber(duration);
          if (!(n > 0)) return 0;
          if (unitIndex >= 2) return n * (scales[unitIndex] / scales[2]);
          return n / (scales[2] / scales[unitIndex]);
        }

        var units = [];
        for (var unitIndex = 0; unitIndex < names.length; unitIndex++) {
          (function (index, name) {
            var unit = {
              name: function () { return name; },
              ordinal: function () { return index; },
              toString: function () { return name; },
              valueOf: function () { return name; },
              equals: function (other) { return other === unit; },
              convert: function (sourceDuration, sourceUnit) {
                if (sourceUnit === null || sourceUnit === undefined) {
                  throw new Error("java.lang.NullPointerException: sourceUnit");
                }
                if (typeof sourceUnit !== "object" || typeof sourceUnit.__timeUnitIndex !== "number") {
                  throw new Error("java.lang.ClassCastException: Not a java.util.concurrent.TimeUnit");
                }
                return convert(sourceDuration, sourceUnit.__timeUnitIndex, index);
              },
              toNanos: function (d) { return convert(d, index, 0); },
              toMicros: function (d) { return convert(d, index, 1); },
              toMillis: function (d) { return convert(d, index, 2); },
              toSeconds: function (d) { return convert(d, index, 3); },
              toMinutes: function (d) { return convert(d, index, 4); },
              toHours: function (d) { return convert(d, index, 5); },
              toDays: function (d) { return convert(d, index, 6); },
              sleep: function (timeout) {
                var millis = durationMillis(timeout, index);
                if (!(millis > 0)) return;
                if (typeof _nativeThreadSleep === "function") {
                  _nativeThreadSleep(isFinite(millis) ? millis : 15000);
                }
              }
            };
            Object.defineProperty(unit, "__timeUnitIndex", {
              value: index, enumerable: false, configurable: true, writable: true
            });
            units.push(unit);
          })(unitIndex, names[unitIndex]);
        }

        function TimeUnitEnum() {
          throw new Error("java.lang.IllegalArgumentException: Cannot instantiate enum java.util.concurrent.TimeUnit");
        }
        // attachIdentity installs a valueOf() returning the package name, so
        // the static enum methods are assigned afterwards.
        var TimeUnitType = attachIdentity(TimeUnitEnum, "java.util.concurrent.TimeUnit");
        for (var i = 0; i < names.length; i++) TimeUnitType[names[i]] = units[i];
        TimeUnitType.values = function () { return units.slice(); };
        TimeUnitType.valueOf = function (name) {
          if (name === null || name === undefined) {
            throw new Error("java.lang.NullPointerException: Name is null");
          }
          var text = String(name);
          for (var j = 0; j < names.length; j++) {
            if (names[j] === text) return units[j];
          }
          throw new Error("java.lang.IllegalArgumentException: No enum constant java.util.concurrent.TimeUnit." + text);
        };
        Packages.java.util.concurrent.TimeUnit = TimeUnitType;
      })();

      // ---- javax.crypto.spec.PBEKeySpec ----
      ensurePath("javax.crypto.spec");
      (function () {
        function charString(value) {
          if (typeof value === "number") return String.fromCharCode(value & 0xffff);
          if (value === null || value === undefined) return "\u0000";
          var text = String(value);
          return text.length ? text.charAt(0) : "\u0000";
        }

        function toCharArray(value) {
          if (value === null || value === undefined) return [];
          if (typeof value === "string" || value instanceof String) {
            var text = String(value);
            var chars = [];
            for (var i = 0; i < text.length; i++) chars.push(text.charAt(i));
            return chars;
          }
          if (typeof value === "object" && typeof value.length === "number") {
            var out = [];
            for (var j = 0; j < value.length; j++) out.push(charString(value[j]));
            return out;
          }
          return [charString(value)];
        }

        function toSaltBytes(value) {
          if (typeof value === "string" || value instanceof String) {
            return compatToByteArray(String(value), "UTF-8");
          }
          if (typeof value === "object" && value !== null && typeof value.length === "number") {
            return compatToByteArray(value);
          }
          throw new Error("java.lang.ClassCastException: cannot convert to byte[]");
        }

        function PBEKeySpec() {
          var args = arguments;
          if (args.length !== 1 && args.length !== 3 && args.length !== 4) {
            throw new Error("java.lang.IllegalArgumentException: wrong number of arguments to PBEKeySpec");
          }
          var password = toCharArray(args[0]);
          var salt = null;
          var iterationCount = 0;
          var keyLength = 0;
          if (args.length >= 3) {
            if (args[1] === null || args[1] === undefined) {
              throw new Error("java.lang.NullPointerException: the salt parameter must be non-null");
            }
            salt = toSaltBytes(args[1]);
            if (salt.length === 0) {
              throw new Error("java.lang.IllegalArgumentException: the salt parameter must not be empty");
            }
            var iteration = Number(args[2]) | 0;
            if (iteration <= 0) {
              throw new Error("java.lang.IllegalArgumentException: invalid iterationCount value");
            }
            iterationCount = iteration;
            if (args.length === 4) {
              var length = Number(args[3]) | 0;
              if (length <= 0) {
                throw new Error("java.lang.IllegalArgumentException: invalid keyLength value");
              }
              keyLength = length;
            }
          }
          return {
            __legadoPBEKeySpec: true,
            clearPassword: function () {
              if (password !== null) {
                for (var i = 0; i < password.length; i++) password[i] = " ";
                password = null;
              }
            },
            getPassword: function () {
              if (password === null) {
                throw new Error("java.lang.IllegalStateException: password has been cleared");
              }
              return password.slice();
            },
            getSalt: function () {
              return salt === null ? null : salt.slice();
            },
            getIterationCount: function () { return iterationCount; },
            getKeyLength: function () { return keyLength; }
          };
        }
        Packages.javax.crypto.spec.PBEKeySpec = attachIdentity(PBEKeySpec, "javax.crypto.spec.PBEKeySpec");
      })();

      // ---- okio.ByteString ----
      ensurePath("okio");
      (function () {
        var BASE64_PADDING = 2;      // Android Base64.NO_WRAP: standard alphabet, padding kept
        var BASE64_URL_SAFE = 10;    // NO_WRAP | URL_SAFE: URL-safe alphabet, padding kept

        function digestBytes(algorithm, bytes) {
          var out = _nativeMessageDigestBytes(algorithm, bytes);
          if (!out) throw new Error("java.security.NoSuchAlgorithmException: " + algorithm);
          return compatSignedList(out);
        }

        function hmacBytes(algorithm, bytes, key) {
          if (key === null || key === undefined) {
            throw new Error("java.lang.NullPointerException: key");
          }
          if (typeof key !== "object" || key.__legadoByteString !== true) {
            throw new Error("java.lang.ClassCastException: key must be okio.ByteString");
          }
          var out = _nativeHmacBytes(bytes, key.toByteArray(), algorithm);
          if (!out) throw new Error("java.security.NoSuchAlgorithmException: " + algorithm);
          return compatSignedList(out);
        }

        function decodeHex(text) {
          if (text.length % 2 !== 0) {
            throw new Error("java.lang.IllegalArgumentException: Unexpected hex string: " + text);
          }
          function digit(ch) {
            var code = ch.charCodeAt(0);
            if (code >= 48 && code <= 57) return code - 48;
            if (code >= 97 && code <= 102) return code - 87;
            if (code >= 65 && code <= 70) return code - 55;
            throw new Error("java.lang.IllegalArgumentException: Unexpected hex digit: " + ch);
          }
          var out = [];
          for (var i = 0; i < text.length; i += 2) {
            out.push(compatSignedByte((digit(text.charAt(i)) << 4) + digit(text.charAt(i + 1))));
          }
          return out;
        }

        function decodeBase64(input) {
          var limit = input.length;
          while (limit > 0) {
            var tail = input.charAt(limit - 1);
            if (tail !== "=" && tail !== "\n" && tail !== "\r" && tail !== " " && tail !== "\t") break;
            limit--;
          }
          var out = [];
          var inCount = 0;
          var word = 0;
          for (var pos = 0; pos < limit; pos++) {
            var ch = input.charAt(pos);
            var code = input.charCodeAt(pos);
            var bits;
            if (code >= 65 && code <= 90) bits = code - 65;
            else if (code >= 97 && code <= 122) bits = code - 71;
            else if (code >= 48 && code <= 57) bits = code + 4;
            else if (ch === "+" || ch === "-") bits = 62;
            else if (ch === "/" || ch === "_") bits = 63;
            else if (ch === "\n" || ch === "\r" || ch === " " || ch === "\t") continue;
            else return null;
            word = (word << 6) | bits;
            inCount++;
            if (inCount % 4 === 0) {
              out.push(compatSignedByte((word >> 16) & 255));
              out.push(compatSignedByte((word >> 8) & 255));
              out.push(compatSignedByte(word & 255));
            }
          }
          var last = inCount % 4;
          if (last === 1) return null;
          if (last === 2) {
            word = word << 12;
            out.push(compatSignedByte((word >> 16) & 255));
          } else if (last === 3) {
            word = word << 6;
            out.push(compatSignedByte((word >> 16) & 255));
            out.push(compatSignedByte((word >> 8) & 255));
          }
          return out;
        }

        function bytesOf(value) {
          if (value === null || value === undefined) {
            throw new Error("java.lang.NullPointerException");
          }
          if (typeof value === "object" && value.__legadoByteString === true) {
            return value.toByteArray();
          }
          if (Array.isArray(value)
              || (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView && ArrayBuffer.isView(value))
              || (typeof value === "object" && typeof value.length === "number")) {
            return compatToByteArray(value);
          }
          throw new Error("java.lang.ClassCastException: expected okio.ByteString or byte[]");
        }

        function codePointIndexToCharIndex(text, limit) {
          var charCount = 0;
          var codePoints = 0;
          for (var pos = 0; pos < text.length;) {
            var cp = text.codePointAt(pos);
            var width = cp > 0xffff ? 2 : 1;
            if (codePoints++ === limit) return charCount;
            if ((cp !== 0x0a && cp !== 0x0d && (cp < 0x20 || (cp >= 0x7f && cp <= 0x9f)))
                || cp === 0xfffd) {
              return -1;
            }
            charCount += width;
            pos += width;
          }
          return charCount;
        }

        function makeByteString(input) {
          var bytes = [];
          for (var i = 0; i < input.length; i++) bytes.push(compatSignedByte(input[i]));
          var size = bytes.length;

          var api = {
            __legadoByteString: true,
            size: function () { return size; },
            getByte: function (index) {
              var i = Number(index) | 0;
              if (i < 0 || i >= size) {
                throw new Error("java.lang.ArrayIndexOutOfBoundsException: Index " + i + " out of bounds for length " + size);
              }
              return bytes[i];
            },
            toByteArray: function () { return bytes.slice(); },
            utf8: function () { return _nativeBytesToStr(bytes, "UTF-8"); },
            string: function (charset) {
              if (charset === null || charset === undefined) {
                throw new Error("java.lang.NullPointerException: charset");
              }
              return _nativeBytesToStr(bytes, compatCharsetName(charset));
            },
            hex: function () { return compatHexLower(bytes); },
            base64: function () { return _nativeBase64EncodeBytes(bytes, BASE64_PADDING); },
            base64Url: function () { return _nativeBase64EncodeBytes(bytes, BASE64_URL_SAFE); },
            md5: function () { return makeByteString(digestBytes("MD5", bytes)); },
            sha1: function () { return makeByteString(digestBytes("SHA-1", bytes)); },
            sha256: function () { return makeByteString(digestBytes("SHA-256", bytes)); },
            sha512: function () { return makeByteString(digestBytes("SHA-512", bytes)); },
            hmacSha1: function (key) { return makeByteString(hmacBytes("HmacSHA1", bytes, key)); },
            hmacSha256: function (key) { return makeByteString(hmacBytes("HmacSHA256", bytes, key)); },
            hmacSha512: function (key) { return makeByteString(hmacBytes("HmacSHA512", bytes, key)); },
            toAsciiLowercase: function () {
              var changed = false;
              var copy = bytes.slice();
              for (var k = 0; k < copy.length; k++) {
                var b = copy[k] & 255;
                if (b >= 65 && b <= 90) {
                  copy[k] = compatSignedByte(b + 32);
                  changed = true;
                }
              }
              return changed ? makeByteString(copy) : api;
            },
            toAsciiUppercase: function () {
              var changed = false;
              var copy = bytes.slice();
              for (var k = 0; k < copy.length; k++) {
                var b = copy[k] & 255;
                if (b >= 97 && b <= 122) {
                  copy[k] = compatSignedByte(b - 32);
                  changed = true;
                }
              }
              return changed ? makeByteString(copy) : api;
            },
            substring: function (beginIndex, endIndex) {
              var begin = beginIndex === undefined ? 0 : (Number(beginIndex) | 0);
              var end = endIndex === undefined ? size : (Number(endIndex) | 0);
              if (begin < 0) throw new Error("java.lang.IllegalArgumentException: beginIndex < 0");
              if (end > size) throw new Error("java.lang.IllegalArgumentException: endIndex > length(" + size + ")");
              if (end - begin < 0) throw new Error("java.lang.IllegalArgumentException: endIndex < beginIndex");
              if (begin === 0 && end === size) return api;
              return makeByteString(bytes.slice(begin, end));
            },
            rangeEquals: function (offset, other, otherOffset, byteCount) {
              var o = Number(offset) | 0;
              var oo = Number(otherOffset) | 0;
              var count = Number(byteCount) | 0;
              var data = bytesOf(other);
              if (count < 0 || o < 0 || o > size - count || oo < 0 || oo > data.length - count) return false;
              for (var i = 0; i < count; i++) {
                if ((bytes[o + i] & 255) !== (data[oo + i] & 255)) return false;
              }
              return true;
            },
            startsWith: function (prefix) {
              var data = bytesOf(prefix);
              return api.rangeEquals(0, data, 0, data.length);
            },
            endsWith: function (suffix) {
              var data = bytesOf(suffix);
              return api.rangeEquals(size - data.length, data, 0, data.length);
            },
            copyInto: function (offset, target, targetOffset, byteCount) {
              var o = Number(offset) | 0;
              var to = Number(targetOffset) | 0;
              var count = Number(byteCount) | 0;
              if (!target || typeof target.length !== "number") {
                throw new Error("java.lang.NullPointerException: target");
              }
              if (o < 0 || to < 0 || count < 0 || o + count > size || to + count > target.length) {
                throw new Error("java.lang.IndexOutOfBoundsException: source/target range out of bounds");
              }
              for (var i = 0; i < count; i++) target[to + i] = bytes[o + i];
            },
            indexOf: function (other, fromIndex) {
              var data = bytesOf(other);
              var from = fromIndex === undefined ? 0 : (Number(fromIndex) | 0);
              var limit = size - data.length;
              for (var i = Math.max(from, 0); i <= limit; i++) {
                if (api.rangeEquals(i, data, 0, data.length)) return i;
              }
              return -1;
            },
            lastIndexOf: function (other, fromIndex) {
              var data = bytesOf(other);
              var from = fromIndex === undefined ? size : (Number(fromIndex) | 0);
              var limit = size - data.length;
              var start = Math.min(from, limit);
              for (var i = start; i >= 0; i--) {
                if (api.rangeEquals(i, data, 0, data.length)) return i;
              }
              return -1;
            },
            equals: function (other) {
              if (other === api) return true;
              if (!other || typeof other !== "object" || other.__legadoByteString !== true) return false;
              if (other.size() !== size) return false;
              var data = other.toByteArray();
              for (var i = 0; i < size; i++) {
                if ((bytes[i] & 255) !== (data[i] & 255)) return false;
              }
              return true;
            },
            hashCode: function () {
              var result = 1;
              for (var i = 0; i < size; i++) {
                result = (Math.imul(result, 31) + bytes[i]) | 0;
              }
              return result;
            },
            compareTo: function (other) {
              if (other === null || other === undefined) {
                throw new Error("java.lang.NullPointerException: other");
              }
              if (typeof other !== "object" || other.__legadoByteString !== true) {
                throw new Error("java.lang.ClassCastException: other must be okio.ByteString");
              }
              var data = other.toByteArray();
              var shared = Math.min(size, data.length);
              for (var i = 0; i < shared; i++) {
                var a = bytes[i] & 255;
                var b = data[i] & 255;
                if (a !== b) return a < b ? -1 : 1;
              }
              if (size === data.length) return 0;
              return size < data.length ? -1 : 1;
            },
            toString: function () {
              if (size === 0) return "[size=0]";
              var text = api.utf8();
              var index = codePointIndexToCharIndex(text, 64);
              if (index === -1) {
                if (size <= 64) return "[hex=" + api.hex() + "]";
                return "[size=" + size + " hex=" + api.substring(0, 64).hex() + "\u2026]";
              }
              var safeText = text.substring(0, index)
                .replace(/\\/g, "\\\\")
                .replace(/\n/g, "\\n")
                .replace(/\r/g, "\\r");
              if (index < text.length) return "[size=" + size + " text=" + safeText + "\u2026]";
              return "[text=" + safeText + "]";
            }
          };
          return api;
        }

        var ByteString = {
          EMPTY: makeByteString([]),
          of: function () {
            var args = arguments;
            if (args.length === 1
                && args[0] !== null && typeof args[0] === "object" && typeof args[0].length === "number") {
              return makeByteString(compatToByteArray(args[0]));
            }
            if (args.length === 3
                && args[0] !== null && typeof args[0] === "object" && typeof args[0].length === "number") {
              var source = compatToByteArray(args[0]);
              var offset = Number(args[1]) | 0;
              var count = Number(args[2]) | 0;
              if (offset < 0 || count < 0 || offset + count > source.length) {
                throw new Error("java.lang.IndexOutOfBoundsException: offset=" + offset + " byteCount=" + count + " size=" + source.length);
              }
              return makeByteString(source.slice(offset, offset + count));
            }
            var bytes = [];
            for (var i = 0; i < args.length; i++) bytes.push(compatSignedByte(args[i]));
            return makeByteString(bytes);
          },
          encodeUtf8: function (string) {
            if (string === null || string === undefined) {
              throw new Error("java.lang.NullPointerException: string");
            }
            return makeByteString(_nativeStrToBytes(String(string), "UTF-8"));
          },
          encodeString: function (string, charset) {
            if (string === null || string === undefined) {
              throw new Error("java.lang.NullPointerException: string");
            }
            if (charset === null || charset === undefined) {
              throw new Error("java.lang.NullPointerException: charset");
            }
            return makeByteString(_nativeStrToBytes(String(string), compatCharsetName(charset)));
          },
          decodeHex: function (string) {
            if (string === null || string === undefined) {
              throw new Error("java.lang.NullPointerException: string");
            }
            return makeByteString(decodeHex(String(string)));
          },
          decodeBase64: function (string) {
            if (string === null || string === undefined) return null;
            var decoded = decodeBase64(String(string));
            return decoded === null ? null : makeByteString(decoded);
          }
        };
        Packages.okio.ByteString = attachIdentity(ByteString, "okio.ByteString");
      })();

      // ---- okhttp3.MultipartBody ----
      (function () {
        ensurePath("okhttp3");

        function mediaTypeString(mediaType) {
          if (mediaType === null || mediaType === undefined) return "";
          if (typeof mediaType === "string" || mediaType instanceof String) return String(mediaType);
          if (typeof mediaType.mediaType === "string") return mediaType.mediaType;
          return String(mediaType);
        }

        function topLevelType(mediaType) {
          var text = mediaTypeString(mediaType);
          var semi = text.indexOf(";");
          if (semi >= 0) text = text.slice(0, semi);
          text = text.replace(/^\s+|\s+$/g, "");
          var slash = text.indexOf("/");
          return (slash >= 0 ? text.slice(0, slash) : text).toLowerCase();
        }

        function parseMediaType(text) {
          var existing = Packages.okhttp3 && Packages.okhttp3.MediaType;
          if (existing && typeof existing.parse === "function") {
            var parsed = existing.parse(String(text));
            if (parsed) return parsed;
          }
          return {
            __legadoMediaType: true,
            mediaType: String(text),
            toString: function () { return String(text); },
            valueOf: function () { return String(text); }
          };
        }

        function buildHeaders(pairs) {
          var Headers = Packages.okhttp3 && Packages.okhttp3.Headers;
          if (Headers && typeof Headers.Builder === "function") {
            var builder = new Headers.Builder();
            for (var i = 0; i < pairs.length; i++) builder.add(pairs[i][0], pairs[i][1]);
            return builder.build();
          }
          var list = [];
          for (var j = 0; j < pairs.length; j++) list.push([pairs[j][0], pairs[j][1]]);
          return {
            __okhttpHeaders: true,
            size: function () { return list.length; },
            name: function (i) { return list[i] ? list[i][0] : null; },
            value: function (i) { return list[i] ? list[i][1] : null; },
            get: function (name) {
              var lower = String(name || "").toLowerCase();
              for (var k = list.length - 1; k >= 0; k--) {
                if (list[k][0].toLowerCase() === lower) return list[k][1];
              }
              return null;
            }
          };
        }

        function headerValue(headers, name) {
          if (headers === null || headers === undefined) return null;
          if (typeof headers.get === "function") return headers.get(name);
          var lower = String(name || "").toLowerCase();
          for (var key in headers) {
            if (Object.prototype.hasOwnProperty.call(headers, key)
                && String(key).toLowerCase() === lower && typeof headers[key] !== "function") {
              return headers[key];
            }
          }
          return null;
        }

        function forEachHeader(headers, callback) {
          if (headers === null || headers === undefined) return;
          if (typeof headers.size === "function"
              && typeof headers.name === "function" && typeof headers.value === "function") {
            var count = Number(headers.size()) | 0;
            for (var i = 0; i < count; i++) callback(headers.name(i), headers.value(i));
            return;
          }
          if (Array.isArray(headers._pairs)) {
            for (var p = 0; p < headers._pairs.length; p++) callback(headers._pairs[p][0], headers._pairs[p][1]);
            return;
          }
          for (var key in headers) {
            if (Object.prototype.hasOwnProperty.call(headers, key) && typeof headers[key] !== "function") {
              callback(key, headers[key]);
            }
          }
        }

        function escapeQuoted(text) {
          return String(text)
            .replace(/\n/g, "%0A")
            .replace(/\r/g, "%0D")
            .replace(/"/g, "%22");
        }

        function requireRequestBody(body) {
          if (body === null || body === undefined) {
            throw new Error("java.lang.NullPointerException: body");
          }
          if (typeof body !== "object" || body.__legadoRequestBody !== true) {
            throw new Error("java.lang.ClassCastException: body must be okhttp3.RequestBody");
          }
        }

        function makePart(headers, body) {
          return {
            __legadoMultipartPart: true,
            headers: function () { return headers; },
            body: function () { return body; }
          };
        }

        function createPart(headers, body) {
          requireRequestBody(body);
          if (headers !== null && headers !== undefined) {
            if (headerValue(headers, "Content-Type") !== null) {
              throw new Error("java.lang.IllegalArgumentException: Unexpected header: Content-Type");
            }
            if (headerValue(headers, "Content-Length") !== null) {
              throw new Error("java.lang.IllegalArgumentException: Unexpected header: Content-Length");
            }
          } else {
            headers = null;
          }
          return makePart(headers, body);
        }

        function bodyContentType(body) {
          var contentType = body ? body.contentType : null;
          if (contentType === null || contentType === undefined) return null;
          if (typeof contentType === "string" || contentType instanceof String) return String(contentType);
          if (typeof contentType.mediaType === "string") return contentType.mediaType;
          return String(contentType);
        }

        function bodyBytes(body) {
          if (!body) return [];
          var data = body.data;
          if (data === null || data === undefined) return [];
          if (typeof data === "string" || data instanceof String) {
            return compatToByteArray(String(data), "UTF-8");
          }
          if (Array.isArray(data)
              || (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView && ArrayBuffer.isView(data))
              || (typeof data === "object" && typeof data.length === "number")) {
            return compatToByteArray(data);
          }
          return compatToByteArray(String(data), "UTF-8");
        }

        function createStringPartBody(value) {
          return {
            __legadoRequestBody: true,
            contentType: null,
            data: String(value)
          };
        }

        function createFormData(name, filename, body) {
          if (name === null || name === undefined) {
            throw new Error("java.lang.NullPointerException: name");
          }
          if (body === null || body === undefined) {
            throw new Error("java.lang.NullPointerException: body");
          }
          var disposition = 'form-data; name="' + escapeQuoted(String(name)) + '"';
          if (filename !== null && filename !== undefined) {
            disposition += '; filename="' + escapeQuoted(String(filename)) + '"';
          }
          var headers = buildHeaders([["Content-Disposition", disposition]]);
          return createPart(headers, body);
        }

        function appendAscii(out, text) {
          var bytes = compatToByteArray(String(text), "UTF-8");
          for (var i = 0; i < bytes.length; i++) out.push(bytes[i]);
        }

        function serializeParts(boundaryText, parts) {
          var out = [];
          var boundaryBytes = compatToByteArray(boundaryText, "UTF-8");
          for (var i = 0; i < parts.length; i++) {
            var part = parts[i];
            var headers = part.headers();
            var body = part.body();
            appendAscii(out, "--");
            for (var b = 0; b < boundaryBytes.length; b++) out.push(boundaryBytes[b]);
            appendAscii(out, "\r\n");
            forEachHeader(headers, function (name, value) {
              appendAscii(out, String(name) + ": " + String(value) + "\r\n");
            });
            var contentType = bodyContentType(body);
            if (contentType !== null) appendAscii(out, "Content-Type: " + contentType + "\r\n");
            var bytes = bodyBytes(body);
            appendAscii(out, "Content-Length: " + bytes.length + "\r\n");
            appendAscii(out, "\r\n");
            for (var k = 0; k < bytes.length; k++) out.push(bytes[k]);
            appendAscii(out, "\r\n");
          }
          appendAscii(out, "--");
          for (var j = 0; j < boundaryBytes.length; j++) out.push(boundaryBytes[j]);
          appendAscii(out, "--\r\n");
          return out;
        }

        function wrapPartList(parts) {
          var list = parts.slice();
          function hidden(name, value) {
            Object.defineProperty(list, name, {
              value: value, enumerable: false, configurable: true, writable: true
            });
          }
          hidden("size", function () { return list.length; });
          hidden("get", function (index) { return list[Number(index) | 0]; });
          hidden("toArray", function () { return list.slice(); });
          return list;
        }

        function makeMultipartBody(boundaryText, mediaType, parts) {
          var typeText = mediaTypeString(mediaType);
          // Snapshot the builder's parts so reusing the Builder after build()
          // cannot change an already-built body's count, bytes or length.
          var bodyParts = parts.slice();
          var serialized = serializeParts(boundaryText, bodyParts);
          return {
            __legadoRequestBody: true,
            __legadoMultipartBody: true,
            contentType: typeText + "; boundary=" + boundaryText,
            data: serialized,
            type: function () { return parseMediaType(typeText); },
            boundary: function () { return boundaryText; },
            contentTypeString: function () { return typeText + "; boundary=" + boundaryText; },
            size: function () { return bodyParts.length; },
            parts: function () { return wrapPartList(bodyParts); },
            part: function (index) {
              var i = Number(index) | 0;
              if (i < 0 || i >= bodyParts.length) {
                throw new Error("java.lang.IndexOutOfBoundsException: index " + i + " out of bounds for length " + bodyParts.length);
              }
              return bodyParts[i];
            },
            contentLength: function () { return serialized.length; }
          };
        }

        var MIXED = parseMediaType("multipart/mixed");
        var ALTERNATIVE = parseMediaType("multipart/alternative");
        var DIGEST = parseMediaType("multipart/digest");
        var PARALLEL = parseMediaType("multipart/parallel");
        var FORM = parseMediaType("multipart/form-data");

        function MultipartBody() {
          throw new Error("java.lang.IllegalArgumentException: okhttp3.MultipartBody cannot be constructed directly");
        }

        function MultipartBodyBuilder(boundary) {
          var boundaryText = boundary === undefined || boundary === null
            ? String(Packages.java.util.UUID.randomUUID())
            : String(boundary);
          var mediaType = MIXED;
          var parts = [];
          var builder = {
            setType: function (type) {
              if (type === null || type === undefined) {
                throw new Error("java.lang.NullPointerException: type");
              }
              if (topLevelType(type) !== "multipart") {
                throw new Error("java.lang.IllegalArgumentException: multipart != " + mediaTypeString(type));
              }
              mediaType = parseMediaType(mediaTypeString(type));
              return builder;
            },
            addPart: function (first, second) {
              if (arguments.length === 1) {
                if (first && typeof first === "object" && first.__legadoMultipartPart === true) {
                  parts.push(first);
                } else {
                  parts.push(createPart(null, first));
                }
              } else {
                parts.push(createPart(first, second));
              }
              return builder;
            },
            addFormDataPart: function (name, first, second) {
              if (arguments.length === 2) {
                if (first === null || first === undefined) {
                  throw new Error("java.lang.NullPointerException: value");
                }
                parts.push(createFormData(name, null, createStringPartBody(first)));
              } else if (arguments.length === 3) {
                parts.push(createFormData(name, first, second));
              } else {
                throw new Error("java.lang.IllegalArgumentException: wrong number of arguments to addFormDataPart");
              }
              return builder;
            },
            build: function () {
              if (parts.length === 0) {
                throw new Error("java.lang.IllegalStateException: Multipart body must have at least one part.");
              }
              return makeMultipartBody(boundaryText, mediaType, parts);
            }
          };
          return builder;
        }

        MultipartBody.Builder = attachIdentity(function (boundary) {
          return new MultipartBodyBuilder(boundary);
        }, "okhttp3.MultipartBody$Builder");
        MultipartBody.Part = attachIdentity({
          create: function (first, second) {
            if (arguments.length === 2) return createPart(first, second);
            return createPart(null, first);
          },
          createFormData: function (name, first, second) {
            if (arguments.length === 3) return createFormData(name, first, second);
            return createFormData(name, null, createStringPartBody(first));
          }
        }, "okhttp3.MultipartBody$Part");
        MultipartBody.MIXED = MIXED;
        MultipartBody.ALTERNATIVE = ALTERNATIVE;
        MultipartBody.DIGEST = DIGEST;
        MultipartBody.PARALLEL = PARALLEL;
        MultipartBody.FORM = FORM;
        Packages.okhttp3.MultipartBody = attachIdentity(MultipartBody, "okhttp3.MultipartBody");
      })();
    })(typeof globalThis !== "undefined" ? globalThis : this);
    """#
}

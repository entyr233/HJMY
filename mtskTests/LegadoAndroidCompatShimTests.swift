import Foundation
import XCTest
@testable import mtsk

/// Locks the Batch C Android compatibility shims injected into the Legado JS
/// prelude: java.util.concurrent.TimeUnit, okio.ByteString,
/// okhttp3.MultipartBody and javax.crypto.spec.PBEKeySpec. Also verifies the
/// existing crypto shims and a real source jsLib keep working unchanged.
final class LegadoAndroidCompatShimTests: XCTestCase {
    private let analyzer = LegadoRuleAnalyzer(
        htmlXPathParser: HTMLXPathParser(), jsonPathParser: JSONPathParser(),
        javaScriptRuntime: JSRuntime(environment: .current, cryptoBridge: CryptoBridge()),
        urlNormalizer: URLNormalizer()
    )

    private func parameters(jsLib: String? = nil) throws -> LegadoRuntimeParams {
        var raw: [String: Any] = [
            "bookSourceName": "垫片兼容性样例",
            "bookSourceUrl": "https://compat.example"
        ]
        if let jsLib { raw["jsLib"] = jsLib }
        let source = try LegadoSourceAdapter.decodeLegadoSource(from: raw)
        return LegadoRuntimeParams(
            key: "书", page: 1, baseURL: source.bookSourceUrl,
            book: [:], chapter: [:], filters: [:], source: source
        )
    }

    private func js(_ script: String, jsLib: String? = nil) throws -> String {
        let params = try parameters(jsLib: jsLib)
        let state = LegadoRuleEvaluationState(content: "", baseURL: params.baseURL)
        let output = try analyzer.evaluateLegadoJS(
            script: script, result: "", params: params, state: state
        )
        return try XCTUnwrap(output as? String)
    }

    private func assertJSError(
        _ script: String,
        contains expected: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try js(script), file: file, line: line) { error in
            guard case ReaderError.javaScriptExecutionFailed(let message) = error else {
                XCTFail("Unexpected error: \(error)", file: file, line: line)
                return
            }
            XCTAssertTrue(
                message.contains(expected),
                "Expected error containing \(expected), got: \(message)",
                file: file, line: line
            )
        }
    }

    // MARK: - java.util.concurrent.TimeUnit

    func testTimeUnitEnumConversionsSaturationAndSleepMatchAndroid() throws {
        let enumResult = try js(#"""
        var TU = Packages.java.util.concurrent.TimeUnit;
        [
          TU.values().length,
          TU.valueOf('SECONDS') === TU.SECONDS,
          TU.SECONDS.name(),
          TU.DAYS.ordinal(),
          String(TU.HOURS),
          TU.SECONDS === TU.SECONDS,
          typeof TU.SECONDS.sleep
        ].join('|')
        """#)
        XCTAssertEqual(enumResult, "7|true|SECONDS|6|HOURS|true|function")

        let conversions = try js(#"""
        var TU = Packages.java.util.concurrent.TimeUnit;
        var MAX = Number('9223372036854775807');
        var MIN = Number('-9223372036854775808');
        [
          TU.SECONDS.toMillis(2),
          TU.MILLISECONDS.toSeconds(1999),
          TU.MILLISECONDS.toSeconds(-1999),
          TU.MINUTES.convert(150, TU.SECONDS),
          TU.SECONDS.convert(2, TU.MINUTES),
          TU.HOURS.toDays(47),
          TU.DAYS.toHours(2),
          TU.NANOSECONDS.toMicros(1500),
          TU.MICROSECONDS.toMillis(1500),
          TU.DAYS.toMinutes(1),
          TU.DAYS.toMillis(1000000000000) === MAX,
          TU.DAYS.toNanos(-1000000000) === MIN
        ].join(',')
        """#)
        XCTAssertEqual(conversions, "2000,1,-1,2,120,1,48,1,1,1440,true,true")

        let sleepResult = try js(#"""
        var TU = Packages.java.util.concurrent.TimeUnit;
        var zero = TU.MILLISECONDS.sleep(0);
        var negative = TU.SECONDS.sleep(-3);
        var positive = TU.MILLISECONDS.sleep(1);
        [typeof zero, typeof negative, typeof positive].join(',')
        """#)
        XCTAssertEqual(sleepResult, "undefined,undefined,undefined")

        assertJSError("Packages.java.util.concurrent.TimeUnit.valueOf('bogus')", contains: "IllegalArgumentException")
        assertJSError("Packages.java.util.concurrent.TimeUnit.valueOf(null)", contains: "NullPointerException")
        assertJSError("Packages.java.util.concurrent.TimeUnit.SECONDS.convert(1, null)", contains: "NullPointerException")
    }

    func testTimeUnitBigIntInputsStayExactUntilNumberReturnContract() throws {
        let result = try js(#"""
        var TU = Packages.java.util.concurrent.TimeUnit;
        [
          TU.NANOSECONDS.toMicros(9007199254741999n),
          TU.NANOSECONDS.toMicros(-9007199254741999n),
          TU.SECONDS.toNanos(9007199n),
          typeof TU.DAYS.toMillis(1000000000000n),
          TU.DAYS.toMillis(1000000000000n) === Number('9223372036854775807'),
          TU.DAYS.toNanos(-1000000000n) === Number('-9223372036854775808'),
          String(TU.NANOSECONDS.toNanos(9007199254740993n)) === String(Number(BigInt('9007199254740993')))
        ].join('|')
        """#)
        XCTAssertEqual(result, "9007199254741|-9007199254741|9007199000000000|number|true|true|true")
    }

    // MARK: - okio.ByteString

    func testByteStringEncodingBase64AndDescriptionMatchOkio() throws {
        let result = try js(#"""
        var BS = Packages.okio.ByteString;
        var utf8 = Packages.java.nio.charset.StandardCharsets.UTF_8;
        var red = BS.encodeUtf8('红笺');
        var hello = BS.encodeUtf8('hello');
        var single = BS.of(251);
        var longText = BS.encodeUtf8('a'.repeat(65));
        var longBinary = BS.decodeHex('ff'.repeat(65));
        [
          red.size(), red.hex(), red.utf8(), red.getByte(0), red.toByteArray().join(','),
          red.string(utf8), BS.encodeString('红笺', utf8).hex(),
          hello.base64(), hello.base64Url(),
          single.hex(), single.base64(), single.base64Url(),
          BS.EMPTY.toString(), hello.toString(), BS.encodeUtf8('a\nb').toString(), BS.of(0).toString(),
          longText.toString(), longBinary.toString()
        ].join('|')
        """#)
        let expected = [
            "6", "e7baa2e7acba", "红笺", "-25", "-25,-70,-94,-25,-84,-70",
            "红笺", "e7baa2e7acba",
            "aGVsbG8=", "aGVsbG8=",
            "fb", "+w==", "-w==",
            "[size=0]", "[text=hello]", "[text=a\\nb]", "[hex=00]",
            "[size=65 text=" + String(repeating: "a", count: 64) + "…]",
            "[size=65 hex=" + String(repeating: "ff", count: 64) + "…]"
        ].joined(separator: "|")
        XCTAssertEqual(result, expected)
    }

    func testByteStringDecodingHashesAndHmacMatchOkio() throws {
        let result = try js(#"""
        var BS = Packages.okio.ByteString;
        var hex = BS.decodeHex('0aFF10');
        var abc = BS.encodeUtf8('abc');
        var msg = BS.encodeUtf8('The quick brown fox jumps over the lazy dog');
        var key = BS.encodeUtf8('key');
        [
          hex.hex(), hex.getByte(0), hex.getByte(1), hex.getByte(2),
          BS.decodeBase64('aGVsbG8=').utf8(),
          BS.decodeBase64('aGVs bG8').utf8(),
          BS.decodeBase64('_w==').hex(), BS.decodeBase64('+w==').hex(),
          BS.decodeBase64('a') === null, BS.decodeBase64('***') === null, BS.decodeBase64(null) === null,
          abc.md5().hex(), abc.sha1().hex(), abc.sha256().hex(), abc.sha512().hex(),
          msg.hmacSha1(key).hex(), msg.hmacSha256(key).hex(), msg.hmacSha512(key).hex(),
          BS.of([1, 2, 3, 4], 1, 2).hex(), BS.of(1, 2, 3, 4).hex(), BS.of().size(), BS.of([]).size()
        ].join('|')
        """#)
        let expected = [
            "0aff10", "10", "-1", "16",
            "hello", "hello", "ff", "fb",
            "true", "true", "true",
            "900150983cd24fb0d6963f7d28e17f72",
            "a9993e364706816aba3e25717850c26c9cd0d89d",
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
            "de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9",
            "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8",
            "b42af09057bac1e2d41708e48a902e09b5ff7f12ab428a4fe86653c73dd248fb82f948a549f7b791a5b41915ee4d1ec3935357e4e2317250d0372afa2ebeeb3a",
            "0203", "01020304", "0", "0"
        ].joined(separator: "|")
        XCTAssertEqual(result, expected)
    }

    func testByteStringSequenceOperationsAndEqualityMatchOkio() throws {
        let result = try js(#"""
        var BS = Packages.okio.ByteString;
        var upper = BS.encodeUtf8('AbC');
        var lower = BS.encodeUtf8('abc');
        var hello = BS.encodeUtf8('hello');
        var target = [0, 0, 0, 0];
        hello.copyInto(1, target, 1, 2);
        [
          upper.toAsciiLowercase().utf8(),
          upper.toAsciiUppercase().utf8(),
          lower.toAsciiLowercase() === lower,
          hello.substring(1, 4).utf8(),
          hello.substring(0, 5) === hello,
          hello.indexOf(BS.encodeUtf8('l')),
          hello.lastIndexOf(BS.encodeUtf8('l')),
          hello.indexOf(BS.encodeUtf8('l'), 3),
          hello.lastIndexOf(BS.encodeUtf8('l'), 2),
          hello.startsWith(BS.encodeUtf8('he')),
          hello.endsWith(BS.encodeUtf8('lo')),
          hello.startsWith([104, 101]),
          hello.rangeEquals(1, BS.encodeUtf8('ell'), 0, 3),
          hello.rangeEquals(4, BS.encodeUtf8('ell'), 0, 3),
          hello.equals(BS.encodeUtf8('hello')),
          lower.equals(upper),
          BS.encodeUtf8('abc').hashCode(),
          BS.encodeUtf8('abc').compareTo(BS.encodeUtf8('abd')),
          BS.of(255).compareTo(BS.of(0)),
          target.join(',')
        ].join('|')
        """#)
        XCTAssertEqual(result, "abc|ABC|true|ell|true|2|3|3|2|true|true|true|true|false|true|false|126145|-1|1|0,101,108,0")

        assertJSError("Packages.okio.ByteString.encodeUtf8('x').getByte(3)", contains: "ArrayIndexOutOfBoundsException")
        assertJSError("Packages.okio.ByteString.encodeUtf8('x').substring(-1, 1)", contains: "beginIndex < 0")
        assertJSError("Packages.okio.ByteString.encodeUtf8('x').substring(0, 2)", contains: "endIndex > length")
        assertJSError("Packages.okio.ByteString.encodeUtf8('xy').substring(2, 1)", contains: "endIndex < beginIndex")
        assertJSError("Packages.okio.ByteString.encodeUtf8(null)", contains: "NullPointerException")
        assertJSError("Packages.okio.ByteString.decodeHex('abc')", contains: "Unexpected hex string")
        assertJSError("Packages.okio.ByteString.decodeHex('zz')", contains: "Unexpected hex digit")
    }

    // MARK: - javax.crypto.spec.PBEKeySpec

    func testPBEKeySpecConstructorsCopiesAndClearingMatchOpenJDK() throws {
        let result = try js(#"""
        var Spec = Packages.javax.crypto.spec.PBEKeySpec;
        var password = ['s', '3', 'c', 'r', 'e', 't'];
        var salt = [1, 2, 3, 4];
        var spec = new Spec(password, salt, 10000, 256);
        password[0] = 'X';
        salt[0] = 9;
        var passwordCopy = spec.getPassword();
        passwordCopy[1] = 'Y';
        var saltCopy = spec.getSalt();
        saltCopy[1] = 8;
        var only = new Spec(['a', 'b']);
        var three = new Spec('pass', [5, 6], 10);
        var wrapped = new Spec(new Packages.java.lang.String('wrapped'), [7], 2, 16);
        [
          spec.getPassword().join(''),
          spec.getSalt().join(','),
          spec.getIterationCount(),
          spec.getKeyLength(),
          only.getPassword().join(''),
          only.getSalt() === null,
          only.getIterationCount(),
          only.getKeyLength(),
          three.getPassword().join(''),
          three.getSalt().join(','),
          three.getIterationCount(),
          three.getKeyLength(),
          new Spec(null).getPassword().length,
          wrapped.getPassword().join(''),
          wrapped.getKeyLength()
        ].join('|')
        """#)
        XCTAssertEqual(result, "s3cret|1,2,3,4|10000|256|ab|true|0|0|pass|5,6|10|0|0|wrapped|16")

        let cleared = try js(#"""
        var Spec = Packages.javax.crypto.spec.PBEKeySpec;
        var spec = new Spec(['a', 'b'], [1, 2], 2, 3);
        var before = spec.getPassword().join('');
        spec.clearPassword();
        spec.clearPassword();
        var message = '';
        try { spec.getPassword(); } catch (e) { message = String(e.message); }
        [before, message, spec.getSalt().join(','), spec.getIterationCount(), spec.getKeyLength()].join('|')
        """#)
        XCTAssertEqual(cleared, "ab|java.lang.IllegalStateException: password has been cleared|1,2|2|3")

        assertJSError("new Packages.javax.crypto.spec.PBEKeySpec(['a'], null, 1)", contains: "NullPointerException")
        assertJSError("new Packages.javax.crypto.spec.PBEKeySpec(['a'], [], 1)", contains: "the salt parameter must not be empty")
        assertJSError("new Packages.javax.crypto.spec.PBEKeySpec(['a'], [1], 0)", contains: "invalid iterationCount value")
        assertJSError("new Packages.javax.crypto.spec.PBEKeySpec(['a'], [1], 1, 0)", contains: "invalid keyLength value")
        assertJSError("new Packages.javax.crypto.spec.PBEKeySpec(['a'], [1])", contains: "wrong number of arguments")
    }

    // MARK: - okhttp3.MultipartBody

    func testMultipartBodyWireFormatAndRequestIntegration() throws {
        let result = try js(#"""
        var MP = Packages.okhttp3.MultipartBody;
        var RB = Packages.okhttp3.RequestBody;
        var MT = Packages.okhttp3.MediaType;
        var builder = new MP.Builder('BOUND');
        builder.setType(MP.FORM);
        builder.addFormDataPart('field', 'value');
        builder.addFormDataPart('file', 'a.txt', RB.create(MT.parse('text/plain'), 'hello'));
        var body = builder.build();
        var request = new Packages.okhttp3.Request.Builder().url('https://upload.example/api').post(body).build();
        var escaped = new MP.Builder('B2').addFormDataPart('a"b\n', 'v').build();
        [
          body.boundary(),
          String(body.type()),
          body.size(),
          body.parts().size(),
          body.parts().get(0).headers().get('Content-Disposition'),
          body.part(1).headers().get('Content-Disposition'),
          body.contentType,
          request.method,
          request.headers['Content-Type'],
          _nativeBytesToStr(request.body, 'UTF-8'),
          body.contentLength(),
          escaped.part(0).headers().get('Content-Disposition'),
          String(escaped.contentType),
          MP.FORM.toString(),
          ['MIXED', 'ALTERNATIVE', 'DIGEST', 'PARALLEL', 'FORM'].map(function (k) { return MP[k].toString(); }).join(',')
        ].join('~')
        """#)
        let wire = [
            "--BOUND\r\n",
            "Content-Disposition: form-data; name=\"field\"\r\n",
            "Content-Length: 5\r\n",
            "\r\n",
            "value\r\n",
            "--BOUND\r\n",
            "Content-Disposition: form-data; name=\"file\"; filename=\"a.txt\"\r\n",
            "Content-Type: text/plain\r\n",
            "Content-Length: 5\r\n",
            "\r\n",
            "hello\r\n",
            "--BOUND--\r\n"
        ].joined()
        let expected = [
            "BOUND", "multipart/form-data", "2", "2",
            "form-data; name=\"field\"",
            "form-data; name=\"file\"; filename=\"a.txt\"",
            "multipart/form-data; boundary=BOUND",
            "POST",
            "multipart/form-data; boundary=BOUND",
            wire,
            "220",
            "form-data; name=\"a%22b%0A\"",
            "multipart/mixed; boundary=B2",
            "multipart/form-data",
            "multipart/mixed,multipart/alternative,multipart/digest,multipart/parallel,multipart/form-data"
        ].joined(separator: "~")
        XCTAssertEqual(result, expected)

        let defaults = try js(#"""
        var MP = Packages.okhttp3.MultipartBody;
        var body = new MP.Builder().addFormDataPart('a', 'b').build();
        [
          body.type().toString(),
          body.boundary().length,
          body.contentType === ('multipart/mixed; boundary=' + body.boundary())
        ].join('|')
        """#)
        XCTAssertEqual(defaults, "multipart/mixed|36|true")
    }

    func testMultipartBodyBuildSnapshotsPartsWhenBuilderIsReused() throws {
        let result = try js(#"""
        var MP = Packages.okhttp3.MultipartBody;
        var builder = new MP.Builder('SNAP');
        builder.addFormDataPart('a', '1');
        var bodyA = builder.build();
        var sizeA = bodyA.size();
        var lengthA = bodyA.contentLength();
        var wireA = _nativeBytesToStr(bodyA.data, 'UTF-8');
        var missingPartError = '';
        try { bodyA.part(1); } catch (e) { missingPartError = String(e.message); }
        builder.addFormDataPart('b', '2');
        var bodyB = builder.build();
        [
          bodyA.size(),
          bodyA.parts().size(),
          bodyA.contentLength() === lengthA,
          _nativeBytesToStr(bodyA.data, 'UTF-8') === wireA,
          bodyA.part(0).body().data,
          missingPartError,
          bodyB.size(),
          bodyB.parts().size(),
          bodyB.part(0).body().data,
          bodyB.part(1).body().data,
          bodyB.contentLength() > lengthA,
          wireA,
          _nativeBytesToStr(bodyB.data, 'UTF-8')
        ].join('~')
        """#)
        let expected = [
            "1",
            "1",
            "true",
            "true",
            "1",
            "java.lang.IndexOutOfBoundsException: index 1 out of bounds for length 1",
            "2",
            "2",
            "1",
            "2",
            "true",
            "--SNAP\r\nContent-Disposition: form-data; name=\"a\"\r\nContent-Length: 1\r\n\r\n1\r\n--SNAP--\r\n",
            "--SNAP\r\nContent-Disposition: form-data; name=\"a\"\r\nContent-Length: 1\r\n\r\n1\r\n--SNAP\r\nContent-Disposition: form-data; name=\"b\"\r\nContent-Length: 1\r\n\r\n2\r\n--SNAP--\r\n"
        ].joined(separator: "~")
        XCTAssertEqual(result, expected)
    }

    func testMultipartBodyRejectsInvalidBuildersAndParts() {        assertJSError(
            "new Packages.okhttp3.MultipartBody.Builder('B').build()",
            contains: "IllegalStateException"
        )
        assertJSError(
            "new Packages.okhttp3.MultipartBody.Builder('B').setType(Packages.okhttp3.MediaType.parse('text/plain'))",
            contains: "multipart !="
        )
        assertJSError(
            #"""
            var MP = Packages.okhttp3.MultipartBody, RB = Packages.okhttp3.RequestBody, MT = Packages.okhttp3.MediaType;
            MP.Part.create(Packages.okhttp3.Headers.of('Content-Type', 'text/plain'), RB.create(MT.parse('text/plain'), 'x'));
            """#,
            contains: "Unexpected header: Content-Type"
        )
        assertJSError(
            #"""
            var MP = Packages.okhttp3.MultipartBody, RB = Packages.okhttp3.RequestBody, MT = Packages.okhttp3.MediaType;
            MP.Part.create(Packages.okhttp3.Headers.of('Content-Length', '1'), RB.create(MT.parse('text/plain'), 'x'));
            """#,
            contains: "Unexpected header: Content-Length"
        )
    }

    // MARK: - Existing shims and source regression

    func testExistingCryptoSpecsAndCipherRemainUnchanged() throws {
        let result = try js(#"""
        var specs = Packages.javax.crypto.spec;
        var secret = new specs.SecretKeySpec([1, 2, 3], 'AES');
        var iv = new specs.IvParameterSpec([0, 1, 2, 3]);
        var gcm = new specs.GCMParameterSpec(128, [4, 5]);
        var cipher = Packages.javax.crypto.Cipher.getInstance('AES/CBC/PKCS5Padding');
        cipher.init(2,
          new specs.SecretKeySpec([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 'AES'),
          new specs.IvParameterSpec([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]));
        var ciphertext = [-20, 40, -69, 17, -66, 114, -110, 50, 121, 26, 106, -79, -64, -24, -37, 117,
                          -79, -25, -59, 66, -33, -99, 29, -83, 39, 45, 93, 36, 77, -122, -23, 126];
        var plain = _nativeBytesToStr(cipher.doFinal(ciphertext), 'UTF-8');
        [
          secret.__legadoSecretKey === true,
          secret.algorithm,
          secret.bytes.join(','),
          iv.__legadoIvSpec === true,
          iv.bytes.join(','),
          gcm.__legadoGcmSpec === true,
          gcm.tagLength,
          gcm.bytes.join(','),
          plain,
          typeof specs.PBEKeySpec
        ].join('|')
        """#)
        XCTAssertEqual(result, "true|AES|1,2,3|true|0,1,2,3|true|128|4,5|compat-regression|function")
    }

    func testExistingQimaoSourceJsLibStillDecodesAndSigns() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("test-sources", isDirectory: true)
            .appendingPathComponent("qimao-hongjian.json")
        let data = try Data(contentsOf: fixture)
        let sources = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        )
        let jsLib = try XCTUnwrap(sources.first?["jsLib"] as? String)
        XCTAssertGreaterThan(jsLib.count, 60_000)

        let result = try js(#"""
        [
          qmMd5('abc'),
          qmSign({b: '2', a: '1'}),
          qmDecode('ABEiM0RVZneImaq7zN3u/2dX7ZHL29tld6BH4E90cYrfi3CjgBf4m12uNJPS7UX0')
        ].join('|')
        """#, jsLib: jsLib)
        XCTAssertEqual(
            result,
            "900150983cd24fb0d6963f7d28e17f72|12eba91ac1503ad62ff49096b82fa411|红笺书源回归-ok"
        )
    }
}

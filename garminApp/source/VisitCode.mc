import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.Time;

// MultiSport's on-device visit code, the Monkey C twin of
// shared/.../code/VisitCode.kt. Same fields, same order, same bytes:
//
//     <windId2><cardServiceId> . <counter> . <guid48> . <cc6> . <flag> . <sig> :
//
// The counter is whole seconds on the .NET tick clock (Unix seconds plus the
// 1970 offset), the guid48 is the installation GUID's 16 bytes in .NET
// Guid.ToByteArray() order as zero-padded decimal triplets, cc6 is the country
// code's characters as triplets, flag is 1 when the clock is trusted, and sig
// is Base64 of the GUID XORed with the little-endian bytes of
// counter * 10_000_000, again as triplets. No secret anywhere: the watch needs
// nothing but the GUID and its own clock.
//
// 64-bit arithmetic throughout: the counter is ~6.4e10 and the tick count
// ~6.4e17, neither of which fits a Number. Monkey C's Long is signed 64-bit,
// and bit operations on it are supported.
module VisitCode {

    const NET_EPOCH_OFFSET_SECONDS = 62135596800l;
    const TICKS_PER_SECOND = 10000000l;

    // The counter field for a moment: whole seconds on the .NET clock.
    function counterFor(unixSeconds as Number) as Long {
        return unixSeconds.toLong() + NET_EPOCH_OFFSET_SECONDS;
    }

    // The full QR payload for a credential at [unixSeconds].
    function generate(cardServiceId as Number, installationId as String, countryCode as String,
                      countryWindId as Number, unixSeconds as Number, serverTime as Boolean) as String {
        var counter = counterFor(unixSeconds);
        var guid = netGuidBytes(installationId);
        var secret = calculateSecret(guid, counter);
        var flag = serverTime ? 1 : 0;
        return twoDigits(countryWindId) + cardServiceId.toString()
            + "." + counter.toString()
            + "." + tripletsOfBytes(guid)
            + "." + tripletsOfString(countryCode)
            + "." + flag.toString()
            + "." + tripletsOfString(base64(secret))
            + ":";
    }

    // The GUID with each of its two 8-byte halves XORed with the little-endian
    // bytes of counter * TICKS_PER_SECOND.
    function calculateSecret(guid as ByteArray, counter as Long) as ByteArray {
        var n = counter * TICKS_PER_SECOND;
        var nb = new [8]b;
        for (var i = 0; i < 8; i++) {
            nb[i] = ((n >> (8 * i)) & 0xFFl).toNumber();
        }
        var out = new [16]b;
        for (var half = 0; half < 2; half++) {
            for (var j = 0; j < 8; j++) {
                out[half * 8 + j] = guid[half * 8 + j] ^ nb[j];
            }
        }
        return out;
    }

    // The 16 bytes of a GUID string in .NET Guid.ToByteArray() order: the first
    // three groups little-endian, the last eight bytes as they are.
    function netGuidBytes(uuid as String) as ByteArray {
        var hex = stripDashes(uuid);
        var be = StringUtil.convertEncodedString(hex, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_HEX,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
        var out = new [16]b;
        out[0] = be[3]; out[1] = be[2]; out[2] = be[1]; out[3] = be[0];
        out[4] = be[5]; out[5] = be[4];
        out[6] = be[7]; out[7] = be[6];
        for (var i = 8; i < 16; i++) { out[i] = be[i]; }
        return out;
    }

    function stripDashes(uuid as String) as String {
        var chars = uuid.toCharArray();
        var out = "";
        for (var i = 0; i < chars.size(); i++) {
            if (chars[i] != '-') { out += chars[i].toString(); }
        }
        return out;
    }

    function twoDigits(value as Number) as String {
        return value < 10 ? "0" + value.toString() : value.toString();
    }

    function threeDigits(value as Number) as String {
        if (value < 10) { return "00" + value.toString(); }
        if (value < 100) { return "0" + value.toString(); }
        return value.toString();
    }

    function tripletsOfBytes(bytes as ByteArray) as String {
        var out = "";
        for (var i = 0; i < bytes.size(); i++) {
            out += threeDigits(bytes[i] & 0xFF);
        }
        return out;
    }

    function tripletsOfString(s as String) as String {
        var chars = s.toCharArray();
        var out = "";
        for (var i = 0; i < chars.size(); i++) {
            out += threeDigits(chars[i].toNumber());
        }
        return out;
    }

    // Standard Base64 with '=' padding, as .NET Convert.ToBase64String.
    function base64(data as ByteArray) as String {
        return StringUtil.convertEncodedString(data, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_BASE64
        }) as String;
    }
}

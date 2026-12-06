import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.StringUtil;

// My Max Fitness's member QR, the Monkey C twin of
// shared/.../code/MaxFitnessQr.kt - same bytes, so a code drawn here scans
// exactly like one drawn on the phone.
//
// The payload is {"memberId":<id>,"time":<epoch millis>}, padded by hand
// (pad = 16 - len % 16, that byte repeated) and then padded again the
// PKCS#7 way - a full block of 0x10s, since the first pad already aligned
// it - the two layers the official app's CryptoJS call produces. That is
// encrypted with AES-256-CBC under the app's shared key and a random IV, and
// the code is Base64 of IV followed by the ciphertext. The member id is the
// only per-member input, so the watch needs nothing but it and its clock.
module MaxFitnessQr {

    // The 32-character key every install of the official app carries, as its
    // UTF-8 bytes: AES-256. A shared app key, not a member's secret.
    const APP_KEY = "a8F@3k!5Lm*1N#2q$r7T%4jP^6dZ&0wx";

    // The code for [memberId] at [timeMillis], with a fresh random IV.
    function generate(memberId as String, timeMillis as Long) as String {
        return encrypt(payload(memberId, timeMillis), Cryptography.randomBytes(16));
    }

    // {"memberId":<id>,"time":<millis>}, spelt as JSON.stringify spells it:
    // a numeric id bare, anything else quoted.
    function payload(memberId as String, timeMillis as Long) as String {
        var id = isNumeric(memberId) ? memberId : "\"" + memberId + "\"";
        return "{\"memberId\":" + id + ",\"time\":" + timeMillis.toString() + "}";
    }

    // Both pads, AES-256-CBC, IV prepended, Base64. [iv] is a parameter so
    // the test can pin it against the phone's reference vector.
    function encrypt(json as String, iv as ByteArray) as String {
        var plain = bytesOf(json);
        var pad = 16 - (plain.size() % 16);
        for (var i = 0; i < pad; i++) { plain.add(pad); }
        // The PKCS#7 layer: the input is block-aligned now, so a whole block.
        for (var i = 0; i < 16; i++) { plain.add(16); }

        var cipher = new Cryptography.Cipher({
            :algorithm => Cryptography.CIPHER_AES256,
            :mode => Cryptography.MODE_CBC,
            :key => bytesOf(APP_KEY),
            :iv => iv
        });
        var combined = iv.slice(0, null);
        combined.addAll(cipher.encrypt(plain));
        return StringUtil.convertEncodedString(combined, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_BASE64
        }) as String;
    }

    function bytesOf(s as String) as ByteArray {
        return StringUtil.convertEncodedString(s, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
    }

    function isNumeric(s as String) as Boolean {
        var chars = s.toCharArray();
        if (chars.size() == 0) { return false; }
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            if (c == '-' && i == 0 && chars.size() > 1) { continue; }
            if (c < '0' || c > '9') { return false; }
        }
        return true;
    }
}

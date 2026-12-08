import Foundation
import CryptoKit

@main struct VionSignatureTests {
    static func check(_ value:@autoclosure ()->Bool,_ message:String) {
        guard value() else{FileHandle.standardError.write(Data((message+"\n").utf8));exit(1)}
    }
    static func hex(_ text:String)->Data {
        let c=Array(text);return Data(stride(from:0,to:c.count,by:2).map{UInt8(String(c[$0...($0+1)]),radix:16)!})
    }
    static func withChecksum(_ data:Data)->Data {data+Data(SHA256.hash(data:data))}
    static func rejected(_ data:Data)->Bool {(try? VionSignatureWire.verifyEnvelope(data))==nil}
    static func main()throws {
        // Generated independently using Python cryptography/OpenSSL.
        // Fixed test-only private scalar 42, NEVER used by application keys.
        let fixture=hex("56494f4e30303032000000027b7d66697874757265046780c5fc70275e2c7061a0e7877bb174deadeb9887027f3fa83654158ba7f50c3cba8c34bc35d20e81f730ac1c7bd6d661a942f90c6a9ca55c512f9e4a001266855011970084a334d97137c59233e67fa630c9bae16b69b3e2655161a8a9bcf245b7dc01d116d4d15ab7b3187e155eaffabbbce147120e64a7bbb0fbd1402384cad2e714f0560965c98b59b70c970bb993d553d3e8129acf4997dc11dfa191e0")
        let verified=try VionSignatureWire.verifyEnvelope(fixture)
        check(verified.payloadEnd==21,"Wrong payload boundary")
        check(verified.signerFingerprint=="6a4a68e95d18c8b19d73383466a1e1a6f5b9121a44cb35b4d8bbf470221b56e0","Cross-platform fingerprint mismatch")
        let payload=Data(fixture.prefix(21))
        let key=P256.Signing.PrivateKey(),publicKey=key.publicKey.x963Representation
        let sig=try key.signature(for:VionSignatureWire.digest(payload:payload,publicKey:publicKey)).rawRepresentation
        let signed=try VionSignatureWire.appendSignature(payload:payload,publicKey:publicKey,signature:sig)
        let roundTrip=try VionSignatureWire.verifyEnvelope(signed)
        check(roundTrip.signerFingerprint==VionSignatureWire.fingerprint(publicKey),"Round trip")
        // Recomputing the checksum after changing any signed component must fail.
        for index in [12,20,22,21+65,21+65+63] {
            var changed=Data(signed.dropLast(32));changed[index] ^= 1
            check(rejected(withChecksum(changed)),"Tampered payload/key/signature accepted")
        }
        check(rejected(Data(signed.dropLast())),"Truncation accepted")
        var wrongHash=signed;wrongHash[wrongHash.count-1] ^= 1
        check(rejected(wrongHash),"Wrong checksum accepted")
        var legacy=payload;legacy.replaceSubrange(0..<8,with:VionSignatureWire.legacyMagic)
        let unsigned=try VionSignatureWire.verifyEnvelope(withChecksum(legacy))
        check(unsigned.signerFingerprint==nil,"Unsigned legacy must not be trusted")
        check(VionSignerTrust.normalized("bad")==nil,"Invalid fingerprint accepted")
        check(VionSignerTrust.normalized(verified.signerFingerprint!.uppercased())==verified.signerFingerprint,"Fingerprint normalization")
        print("Vion P-256 interoperability, signed envelope, tampering and legacy checks passed")
    }
}

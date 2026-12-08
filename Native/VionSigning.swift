import Foundation
import CryptoKit
import Security

// Wire format uses only standard P-256 and SHA-256. No Apple-specific bytes
// leave the device except the standard public point and raw ECDSA signature.
enum VionSignatureError:LocalizedError {
    case keychain(OSStatus), unavailable, corruptKey, invalidSignature
    var errorDescription:String? {
        switch self {
        case .keychain(let status):return "Vion signing key unavailable (Keychain \(status))."
        case .unavailable:return "Hardware signing is unavailable."
        case .corruptKey:return "Stored Vion signing key cannot be opened."
        case .invalidSignature:return "Vion digital signature is invalid."
        }
    }
}
enum VionSignatureWire {
    static let publicKeyBytes=65,signatureBytes=64,checksumBytes=32
    static let legacyMagic=Data("VION0001".utf8)
    static let signedMagic=Data("VION0002".utf8)
    static func fingerprint(_ publicKey:Data)->String {
        SHA256.hash(data:publicKey).map{String(format:"%02x",Int($0))}.joined()
    }
    // Sign SHA-256(payload || SEC1 public key) exactly once. Android can
    // use SHA256withECDSA over those bytes, converting DER to raw r || s.
    static func digest(payload:Data,publicKey:Data)->SHA256.Digest {
        var hash=SHA256();hash.update(data:payload);hash.update(data:publicKey)
        return hash.finalize()
    }
    static func verify(payload:Data,publicKey:Data,signature:Data)->Bool {
        guard publicKey.count==publicKeyBytes,publicKey.first==4,signature.count==signatureBytes,
            let key=try? P256.Signing.PublicKey(x963Representation:publicKey),
            let sig=try? P256.Signing.ECDSASignature(rawRepresentation:signature)
        else{return false}
        return key.isValidSignature(sig,for:digest(payload:payload,publicKey:publicKey))
    }
    static func appendSignature(payload:Data,publicKey:Data,signature:Data)throws->Data {
        guard payload.starts(with:signedMagic),verify(payload:payload,publicKey:publicKey,signature:signature) else{throw VionSignatureError.invalidSignature}
        var bytes=payload
        bytes.append(publicKey);bytes.append(signature)
        bytes.append(contentsOf:SHA256.hash(data:bytes))
        return bytes
    }
    // Called before any manifest/audio parsing. v1 is explicitly unsigned.
    static func verifyEnvelope(_ bytes:Data)throws->(payloadEnd:Int,signerFingerprint:String?) {
        let signed=bytes.starts(with:signedMagic)
        let trailer=checksumBytes+(signed ? publicKeyBytes+signatureBytes:0)
        guard (signed || bytes.starts(with:legacyMagic)),bytes.count>=12+trailer else{throw VionSignatureError.invalidSignature}
        let checksumStart=bytes.count-checksumBytes
        guard Data(SHA256.hash(data:bytes.prefix(checksumStart)))==Data(bytes.suffix(checksumBytes)) else{throw VionSignatureError.invalidSignature}
        let payloadEnd=bytes.count-trailer
        guard signed else{return (payloadEnd,nil)}
        let keyEnd=payloadEnd+publicKeyBytes
        let key=bytes.subdata(in:payloadEnd..<keyEnd)
        let signature=bytes.subdata(in:keyEnd..<checksumStart)
        guard verify(payload:Data(bytes.prefix(payloadEnd)),publicKey:key,signature:signature) else{throw VionSignatureError.invalidSignature}
        return (payloadEnd,fingerprint(key))
    }
}

// Locally authenticated key fingerprints. Never auto-trust a file's own key.
// This is an offline contact pin, not Apple/Google attestation.
enum VionSignerTrust {
    private static let key="MT.vion.trustedSigners.v2"
    static func normalized(_ value:String)->String? {
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard text.utf8.count==64,text.utf8.allSatisfy({(48...57).contains($0) || (97...102).contains($0)}) else{return nil}
        return text
    }
    static func isTrusted(_ fingerprint:String)->Bool {
        (UserDefaults.standard.stringArray(forKey:key) ?? []).contains(fingerprint)
    }
    static func trust(_ fingerprint:String,confirmed:String)->Bool {
        guard let value=normalized(confirmed),value==fingerprint else{return false}
        var pins=Set(UserDefaults.standard.stringArray(forKey:key) ?? [])
        guard pins.contains(value) || pins.count<256 else{return false}
        pins.insert(value);UserDefaults.standard.set(pins.sorted(),forKey:key);return true
    }
    static func revoke(_ fingerprint:String) {
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey:key) ?? []).filter{$0 != fingerprint},forKey:key)
    }
}

enum VionDeviceSigner {
    private static let lock=NSLock()
    private static let service="com.byterbrod.magictiles.vion.signing"
    private static let account="p256-v2"
    private enum Key {
        case enclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(P256.Signing.PrivateKey)
        var publicKey:Data {
            switch self{case .enclave(let k):return k.publicKey.x963Representation
            case .software(let k):return k.publicKey.x963Representation}
        }
        var storage:Data {
            switch self{case .enclave(let k):return Data([1])+k.dataRepresentation
            case .software(let k):return Data([2])+k.rawRepresentation}
        }
        func sign(_ digest:SHA256.Digest)throws->Data {
            switch self{case .enclave(let k):return try k.signature(for:digest).rawRepresentation
            case .software(let k):return try k.signature(for:digest).rawRepresentation}
        }
    }
    private static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,
         kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false]
    }
    private static func readKey()throws->Key? {
        var lookup=query
        lookup[kSecReturnData as String]=true
        lookup[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        let status=SecItemCopyMatching(lookup as CFDictionary,&item)
        if status==errSecItemNotFound{return nil}
        guard status==errSecSuccess else{throw VionSignatureError.keychain(status)}
        guard let stored=item as? Data,let type=stored.first else{throw VionSignatureError.corruptKey}
        let body=Data(stored.dropFirst())
        switch type {
        case 1:return .enclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation:body))
        case 2:return .software(try P256.Signing.PrivateKey(rawRepresentation:body))
        default:throw VionSignatureError.corruptKey
        }
    }
    private static func loadOrCreate()throws->Key {
        if let existing=try readKey(){return existing}
        let generated:Key
        if SecureEnclave.isAvailable {
            guard let access=SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,.privateKeyUsage,nil) else{throw VionSignatureError.unavailable}
            // A failure on a device with an enclave does not silently downgrade.
            generated = .enclave(try SecureEnclave.P256.Signing.PrivateKey(accessControl:access))
        }else{
            // Simulator / devices without a usable enclave: protected Keychain,
            // not hardware-backed. No global secret shared across installations.
            generated = .software(P256.Signing.PrivateKey())
        }
        var attrs=query
        attrs[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attrs[kSecValueData as String]=generated.storage
        let status=SecItemAdd(attrs as CFDictionary,nil)
        if status==errSecDuplicateItem,let existing=try readKey(){return existing}
        guard status==errSecSuccess else{throw VionSignatureError.keychain(status)}
        return generated
    }
    static func sign(_ payload:Data)throws->Data {
        lock.lock();defer{lock.unlock()}
        let key=try loadOrCreate(),publicKey=key.publicKey
        let signature=try key.sign(VionSignatureWire.digest(payload:payload,publicKey:publicKey))
        return try VionSignatureWire.appendSignature(payload:payload,publicKey:publicKey,signature:signature)
    }
    // No identity is created while inspecting another author's file.
    static func existingFingerprint()->String? {
        lock.lock();defer{lock.unlock()}
        guard let key=try? readKey() else{return nil}
        return VionSignatureWire.fingerprint(key.publicKey)
    }
}

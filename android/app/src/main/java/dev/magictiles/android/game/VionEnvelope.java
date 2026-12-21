package dev.magictiles.android.game;

import java.io.*;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.interfaces.ECPublicKey;
import java.security.spec.*;
import java.util.Arrays;

/** Byte-for-byte VION0002 interchange using the platform's JCA primitives.
 * Files can be 132 MiB; authenticated bytes are streamed, not loaded into RAM.
 * A valid signature identifies a key, not a trusted person.
 */
final class VionEnvelope {
    static final int MAX_AUDIO=100<<20, MAX_COVER=8<<20, MAX_HEADER=24<<20, TRAILER=161;
    static final long MAX_SIZE=(long)MAX_AUDIO+MAX_COVER+MAX_HEADER+12+TRAILER;
    static final class Verified {
        final long end; final int manifestLength; final String signer; final int version;
        Verified(long end,int len,String signer,int ver){this.end=end;this.manifestLength=len;this.signer=signer;this.version=ver;}
    }
    static String hex(byte[] bytes) {
        char[] chars="0123456789abcdef".toCharArray(), result=new char[bytes.length*2];
        for(int i=0;i<bytes.length;i++){int b=bytes[i]&255;result[i*2]=chars[b>>>4];result[i*2+1]=chars[b&15];}
        return new String(result);
    }
    private static void require(boolean condition,String message) throws IOException { if(!condition) throw new IOException(message); }
    private static byte[] read(RandomAccessFile r,long at,int n) throws IOException { byte[] b=new byte[n];r.seek(at);r.readFully(b);return b; }
    private static void update(RandomAccessFile file,long count,Signature sig,MessageDigest sha) throws IOException, SignatureException {
        file.seek(0);byte[] buf=new byte[65536];
        while(count>0){int n=(int)Math.min(count,buf.length);file.readFully(buf,0,n);
            if(sig!=null)sig.update(buf,0,n);if(sha!=null)sha.update(buf,0,n);count-=n;}
    }
    private static byte[] concat(byte[]... parts){
        int n=0;for(byte[] p:parts)n+=p.length;byte[] b=new byte[n];int pos=0;
        for(byte[] p:parts){System.arraycopy(p,0,b,pos,p.length);pos+=p.length;}return b;
    }
    private static byte[] fixed(BigInteger value) throws IOException {
        require(value.signum()>=0 && value.bitLength()<=256,"Invalid coordinate");
        byte[] raw=value.toByteArray(), b=new byte[32];int n=Math.min(32,raw.length);
        System.arraycopy(raw,raw.length-n,b,32-n,n);return b;
    }
    private static byte[] point(ECPublicKey key) throws IOException {
        return concat(new byte[]{4},fixed(key.getW().getAffineX()),fixed(key.getW().getAffineY()));
    }
    private static byte[] encodedInt(byte[] bytes) {
        byte[] b=new BigInteger(1,bytes).toByteArray();return concat(new byte[]{2,(byte)b.length},b);
    }
    private static byte[] rawToDer(byte[] raw) {
        byte[] r=encodedInt(Arrays.copyOfRange(raw,0,32)),s=encodedInt(Arrays.copyOfRange(raw,32,64));
        return concat(new byte[]{0x30,(byte)(r.length+s.length)},r,s);
    }
    private static byte[] derToRaw(byte[] signature) throws IOException {
        // JCA returns canonical X9.62 DER. Only single-byte lengths occur for P-256.
        DataInputStream d=new DataInputStream(new ByteArrayInputStream(signature));
        require(d.readUnsignedByte()==0x30 && d.readUnsignedByte()==d.available(),"Invalid signer result");
        byte[][] values=new byte[2][];
        for(int i=0;i<2;i++){require(d.readUnsignedByte()==2,"Invalid signer result");int size=d.readUnsignedByte();
            require(size>=1 && size<=33 && size<=d.available(),"Invalid signer result");byte[] b=new byte[size];d.readFully(b);
            BigInteger v=new BigInteger(b);require(v.signum()>0,"Invalid signer result");values[i]=fixed(v);}
        require(d.available()==0,"Invalid signer result");return concat(values);
    }
    static Verified verify(File f) throws IOException,GeneralSecurityException {
        try(RandomAccessFile r=new RandomAccessFile(f,"r")){
            long len=r.length();require(len<=MAX_SIZE && len>=44,"Invalid Vion file size");
            String magic=new String(read(r,0,8),StandardCharsets.US_ASCII);int ver=magic.equals("VION0002")?2:magic.equals("VION0001")?1:0;
            require(ver!=0,"Unknown Vion version");long end=len-(ver==2?TRAILER:32);
            require(end>=12,"Truncated Vion file");
            String fingerprint=null;
            MessageDigest sha=MessageDigest.getInstance("SHA-256");update(r,len-32,null,sha);
            require(MessageDigest.isEqual(sha.digest(),read(r,len-32,32)),"Vion checksum mismatch");
            if(ver==2){
                byte[] key=read(r,end,65), raw=read(r,end+65,64);
                require(key[0]==4,"Invalid Vion public key");
                AlgorithmParameters ap=AlgorithmParameters.getInstance("EC");ap.init(new ECGenParameterSpec("secp256r1"));
                java.security.spec.ECPoint q=new java.security.spec.ECPoint(new BigInteger(1,Arrays.copyOfRange(key,1,33)),new BigInteger(1,Arrays.copyOfRange(key,33,65)));
                PublicKey pub=KeyFactory.getInstance("EC").generatePublic(new ECPublicKeySpec(q,ap.getParameterSpec(ECParameterSpec.class)));
                Signature verifier=Signature.getInstance("SHA256withECDSA");verifier.initVerify(pub);update(r,end+65,verifier,null);
                require(verifier.verify(rawToDer(raw)),"Invalid Vion signature");fingerprint=hex(sha.digest(key));
            }
            r.seek(8);int n=r.readInt();require(n>0 && n<=MAX_HEADER && n<=end-12,"Invalid manifest size");
            return new Verified(end,n,fingerprint,ver);
        }
    }
    static void seal(File f,PrivateKey secret,ECPublicKey pub) throws IOException,GeneralSecurityException {
        try(RandomAccessFile r=new RandomAccessFile(f,"rw")){
            long end=r.length();require(end>=12 && end<=MAX_SIZE-TRAILER,"Invalid Vion payload size");
            require("VION0002".equals(new String(read(r,0,8),StandardCharsets.US_ASCII)),"Exports must be signed v2");
            byte[] key=point(pub);Signature s=Signature.getInstance("SHA256withECDSA");s.initSign(secret);
            MessageDigest sha=MessageDigest.getInstance("SHA-256");update(r,end,s,sha);s.update(key);sha.update(key);
            byte[] raw=derToRaw(s.sign());sha.update(raw);r.seek(end);r.write(key);r.write(raw);r.write(sha.digest());
        }
    }
}

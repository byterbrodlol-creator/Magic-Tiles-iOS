package dev.magictiles.android.game;
import org.junit.Test;
import static org.junit.Assert.*;
import java.io.*;
import java.security.*;
import java.security.interfaces.ECPublicKey;
import java.util.Arrays;
import java.security.spec.ECGenParameterSpec;
public class VionEnvelopeTest {
 private static byte[] fixture(){String s="56494f4e30303032000000027b7d66697874757265046780c5fc70275e2c7061a0e7877bb174deadeb9887027f3fa83654158ba7f50c3cba8c34bc35d20e81f730ac1c7bd6d661a942f90c6a9ca55c512f9e4a001266855011970084a334d97137c59233e67fa630c9bae16b69b3e2655161a8a9bcf245b7dc01d116d4d15ab7b3187e155eaffabbbce147120e64a7bbb0fbd1402384cad2e714f0560965c98b59b70c970bb993d553d3e8129acf4997dc11dfa191e0";byte[] b=new byte[s.length()/2];for(int i=0;i<b.length;i++)b[i]=(byte)Integer.parseInt(s.substring(i*2,i*2+2),16);return b;}
 @Test public void existingIosFixtureAndAndroidRoundTrip()throws Exception{
  File file=File.createTempFile("vion-fixture",".vion");try{
   try(FileOutputStream output=new FileOutputStream(file)){output.write(fixture());}
   VionEnvelope.Verified v=VionEnvelope.verify(file);assertEquals(21,v.end);
   assertEquals("6a4a68e95d18c8b19d73383466a1e1a6f5b9121a44cb35b4d8bbf470221b56e0",v.signer);
   KeyPairGenerator gen=KeyPairGenerator.getInstance("EC");gen.initialize(new ECGenParameterSpec("secp256r1"));KeyPair k=gen.generateKeyPair();
   try(RandomAccessFile out=new RandomAccessFile(file,"rw")){out.setLength(v.end);}
   VionEnvelope.seal(file,k.getPrivate(),(ECPublicKey)k.getPublic());assertEquals(v.end,VionEnvelope.verify(file).end);
  }finally{file.delete();}
 }
}

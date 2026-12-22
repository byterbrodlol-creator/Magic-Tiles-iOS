package dev.magictiles.android.settings

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import android.util.Base64

// Display is a different trust boundary from upload. The iOS renderer accepts
// larger received JPEGs; its account encoder/server still require 256px/24KiB.
internal const val PROFILE_AVATAR_DISPLAY_MAX_EDGE=512
internal const val PROFILE_AVATAR_DISPLAY_MAX_JPEG_BYTES=128*1024
private const val DISPLAY_MAX_BASE64_CHARS=((PROFILE_AVATAR_DISPLAY_MAX_JPEG_BYTES+2)/3)*4
private const val DISPLAY_MAX_BITMAP_BYTES=4*PROFILE_AVATAR_DISPLAY_MAX_EDGE*PROFILE_AVATAR_DISPLAY_MAX_EDGE

/** Decode only small, entirely offline JPEGs. Invalid input leaves the caller's usual initials/glyph. */
internal fun decodeProfileAvatarForDisplay(encoded:String):Bitmap?{
    if(encoded.length !in 8..DISPLAY_MAX_BASE64_CHARS||encoded.length%4!=0)return null
    val padding=if(encoded.endsWith("=="))2 else if(encoded.endsWith('='))1 else 0
    val expectedBytes=encoded.length/4*3-padding
    if(expectedBytes !in 4..PROFILE_AVATAR_DISPLAY_MAX_JPEG_BYTES)return null
    for(i in 0 until encoded.length-padding){
        val c=encoded[i]
        if(c !in 'A'..'Z'&&c !in 'a'..'z'&&c !in '0'..'9'&&c!='+'&&c!='/')return null
    }
    return runCatching{
        val jpeg=Base64.decode(encoded,Base64.NO_WRAP)
        if(jpeg.size!=expectedBytes||
            jpeg[0]!=0xff.toByte()||jpeg[1]!=0xd8.toByte()||
            jpeg[jpeg.lastIndex-1]!=0xff.toByte()||jpeg.last()!=0xd9.toByte())return null
        val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true;inScaled=false}
        BitmapFactory.decodeByteArray(jpeg,0,jpeg.size,bounds)
        if(bounds.outMimeType!="image/jpeg"||bounds.outWidth !in 1..PROFILE_AVATAR_DISPLAY_MAX_EDGE||
            bounds.outHeight !in 1..PROFILE_AVATAR_DISPLAY_MAX_EDGE)return null
        val options=BitmapFactory.Options().apply{
            inScaled=false
            inPreferredConfig=Bitmap.Config.ARGB_8888
            inPreferredColorSpace=ColorSpace.get(ColorSpace.Named.SRGB)
        }
        BitmapFactory.decodeByteArray(jpeg,0,jpeg.size,options)?.let{bitmap->
            if(bitmap.width==bounds.outWidth&&bitmap.height==bounds.outHeight&&bitmap.allocationByteCount<=DISPLAY_MAX_BITMAP_BYTES)bitmap
            else {bitmap.recycle();null}
        }
    }.getOrNull()
}

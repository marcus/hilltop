package main

/*
#include <jni.h>
static const char *name(JNIEnv *env, jstring action) {
 return (*env)->GetStringUTFChars(env, action, NULL);
}
static void release(JNIEnv *env, jstring action, const char *chars) {
 (*env)->ReleaseStringUTFChars(env, action, chars);
}
static int length(JNIEnv *env, jbyteArray a) {
 return (*env)->GetArrayLength(env, a);
}
static void readBytes(JNIEnv *env, jbyteArray a, int n, void *out) {
 (*env)->GetByteArrayRegion(env, a, 0, n, out);
}
static jbyteArray bytes(JNIEnv *env, void *p, int n) {
 jbyteArray a = (*env)->NewByteArray(env, n);
 if (n && a) (*env)->SetByteArrayRegion(env, a, 0, n, p);
 return a;
}
*/
import "C"
import "unsafe"

// Only the ASCII operation name uses JNI's modified UTF-8. Messages cross
// as bytes so emoji, zeroes and image data make the round trip unchanged.
//
//export Java_com_opentangle_hilltop_Client_exchange
func Java_com_opentangle_hilltop_Client_exchange(env *C.JNIEnv, _ C.jobject, name C.jstring, input C.jbyteArray) C.jbyteArray {
	chars := C.name(env, name)
	action := C.GoString(chars)
	C.release(env, name, chars)
	n := C.length(env, input)
	data := make([]byte, n)
	if n > 0 {
		C.readBytes(env, input, n, unsafe.Pointer(&data[0]))
	}
	out := exchange(action, data)
	return C.bytes(env, unsafe.Pointer(unsafe.SliceData(out)), C.int(len(out)))
}

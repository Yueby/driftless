use crate::api;
use driftless_engine::Engine;
use jni::objects::{JByteBuffer, JClass, JObject, JString};
use jni::sys::{jboolean, jdouble, jint, jlong, jstring, JavaVM, JNI_VERSION_1_6};
use jni::JNIEnv;
use std::ffi::c_void;
use std::path::PathBuf;
use std::{ptr, sync::Once};

static INIT_CONTEXT: Once = Once::new();

#[no_mangle]
pub extern "system" fn JNI_OnLoad(_vm: *mut JavaVM, _reserved: *mut c_void) -> jint {
    api::engine_instance_id();
    JNI_VERSION_1_6
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeInitContext(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
    context: JObject<'_>,
) {
    // JNI_OnLoad has the VM but not the Android application Context object.
    if INIT_CONTEXT.is_completed() {
        return;
    }
    if context.is_null() {
        throw_error(&mut env, "Android Context is null".into());
        return;
    }
    let inputs = env
        .get_java_vm()
        .and_then(|vm| env.new_global_ref(context).map(|context| (vm, context)));
    match inputs {
        Ok((vm, context)) => INIT_CONTEXT.call_once(move || {
            // The Android Context is intentionally kept alive for the process lifetime.
            unsafe {
                ndk_context::initialize_android_context(
                    vm.get_java_vm_pointer().cast(),
                    context.as_obj().as_raw().cast(),
                );
            }
            std::mem::forget(context);
        }),
        Err(error) => throw_error(&mut env, error.to_string()),
    }
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeInitStorage(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
    storage_dir: JString<'_>,
    device_name: JString<'_>,
) {
    let result = (|| {
        let dir = read_java_string(&mut env, &storage_dir)?;
        let name = read_java_string(&mut env, &device_name)?;
        Engine::global()
            .configure_storage(PathBuf::from(dir), (!name.is_empty()).then_some(name))
            .map_err(|error| error.to_string())
    })();
    if let Err(error) = result {
        throw_error(&mut env, error);
    }
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeSetScreenOff(
    _env: JNIEnv<'_>,
    _class: JClass<'_>,
    screen_off: jboolean,
) {
    Engine::global().set_screen_off(screen_off != 0);
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeSetAudioRoute(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
    route_name: JString<'_>,
    is_bluetooth: jboolean,
) {
    match read_java_string(&mut env, &route_name) {
        Ok(route_name) => Engine::global().set_audio_route(route_name, is_bluetooth != 0),
        Err(error) => throw_error(&mut env, error),
    }
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeSetPlaybackMuted(
    _env: JNIEnv<'_>,
    _class: JClass<'_>,
    muted: jboolean,
) {
    Engine::global().set_playback_muted(muted != 0);
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeShouldPauseOnNoisy(
    _env: JNIEnv<'_>,
    _class: JClass<'_>,
) -> jboolean {
    jboolean::from(Engine::global().settings().pause_on_noisy)
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeStopWithNotice(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
    notice: JString<'_>,
) {
    let result = read_java_string(&mut env, &notice).and_then(|notice| {
        Engine::global()
            .stop_with_notice(notice)
            .map_err(|error| error.to_string())
    });
    if let Err(error) = result {
        throw_error(&mut env, error);
    }
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeStartUdpProbe(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
    port: jint,
) -> jstring {
    let result = u16::try_from(port)
        .map_err(|_| format!("invalid UDP port {port}"))
        .and_then(api::start_udp_probe_receiver);
    into_java_string(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeStopEngine(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
) {
    if let Err(error) = api::stop_engine() {
        throw_error(&mut env, error);
    }
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeCaptureStart(
    _env: JNIEnv<'_>,
    _class: JClass<'_>,
    sample_rate: jint,
) -> jboolean {
    jboolean::from(u32::try_from(sample_rate).is_ok_and(driftless_engine::start_playback_capture))
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativePushCapture(
    env: JNIEnv<'_>,
    _class: JClass<'_>,
    buffer: JByteBuffer<'_>,
    frames: jint,
) {
    let Some(samples) = usize::try_from(frames)
        .ok()
        .and_then(|count| count.checked_mul(2))
    else {
        return;
    };
    let (Ok(address), Ok(capacity)) = (
        env.get_direct_buffer_address(&buffer),
        env.get_direct_buffer_capacity(&buffer),
    ) else {
        return;
    };
    if samples > capacity / size_of::<f32>() || !address.cast::<f32>().is_aligned() {
        return;
    }
    // Kotlin owns this native-order direct buffer and reuses it on the calling thread
    // after JNI returns. The ring copies the initialized stereo samples before then.
    let samples = unsafe { std::slice::from_raw_parts(address.cast::<f32>(), samples) };
    driftless_engine::push_playback_capture(samples);
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeCaptureStop(
    _env: JNIEnv<'_>,
    _class: JClass<'_>,
) {
    driftless_engine::stop_playback_capture();
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeStartAudioReceiver(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
    port: jint,
    target_buffer_ms: jdouble,
    try_exclusive: jboolean,
    adaptive_jitter: jboolean,
) -> jstring {
    let result = u16::try_from(port)
        .map_err(|_| format!("invalid receiver port {port}"))
        .and_then(|port| {
            api::start_audio_receiver(
                port,
                target_buffer_ms,
                try_exclusive != 0,
                adaptive_jitter != 0,
            )
        });
    into_java_string(&mut env, result)
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeRespondPairing(
    _env: JNIEnv<'_>,
    _class: JClass<'_>,
    seq: jlong,
    accept: jboolean,
) -> jboolean {
    jboolean::from(
        u64::try_from(seq)
            .is_ok_and(|seq| Engine::global().respond_pairing_request(seq, accept != 0)),
    )
}

#[no_mangle]
pub extern "system" fn Java_com_driftless_app_NativeBridge_nativeGetSnapshotJson(
    mut env: JNIEnv<'_>,
    _class: JClass<'_>,
) -> jstring {
    let result = serde_json::to_string(&api::get_snapshot()).map_err(|error| error.to_string());
    into_java_string(&mut env, result)
}

fn read_java_string(env: &mut JNIEnv<'_>, value: &JString<'_>) -> Result<String, String> {
    env.get_string(value)
        .map(Into::into)
        .map_err(|error| error.to_string())
}

fn into_java_string(env: &mut JNIEnv<'_>, result: Result<String, String>) -> jstring {
    match result.and_then(|text| env.new_string(text).map_err(|error| error.to_string())) {
        Ok(string) => string.into_raw(),
        Err(error) => {
            throw_error(env, error);
            ptr::null_mut()
        }
    }
}

fn throw_error(env: &mut JNIEnv<'_>, error: String) {
    if matches!(env.exception_check(), Ok(false)) {
        let _ = env.throw_new("java/lang/IllegalStateException", error);
    }
}

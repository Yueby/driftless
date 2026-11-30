pub mod api;
mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge. This line may not be accurate, and you can change it according to your needs. */

#[cfg(target_os = "android")]
mod jni_android;

#[no_mangle]
pub extern "C" fn driftless_shutdown_engine() {
    driftless_engine::Engine::global().shutdown();
}

extern crate napi_build;

fn main() {
  // Build scripts are compiled for the *host*, so `#[cfg(target_arch = ...)]`
  // here would describe the build machine, not the wasm target. Check the
  // target Cargo is building for instead.
  if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() != Ok("wasm32") {
    napi_build::setup();
  }
}

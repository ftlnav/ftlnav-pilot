fn main() {
    let release = matches!(std::env::var("PROFILE").as_deref(), Ok("release"));
    let msvc = matches!(std::env::var("CARGO_CFG_TARGET_ENV").as_deref(), Ok("msvc"));
    if release && msvc {
        println!("cargo:rustc-link-arg-bin=ftlnav-pilot=/Brepro");
    }
    tauri_build::build()
}

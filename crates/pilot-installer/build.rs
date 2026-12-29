use sha2::{Digest, Sha256};
use std::env;
use std::fs;
use std::path::PathBuf;

fn main() {
    println!("cargo:rerun-if-env-changed=FTLNAV_INSTALLER_PAYLOAD_ZIP");
    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR"));
    let payload_out = out_dir.join("embedded_payload.zip");
    let sha_out = out_dir.join("embedded_payload_sha256.txt");

    if let Ok(zip_path) = env::var("FTLNAV_INSTALLER_PAYLOAD_ZIP") {
        let trimmed = zip_path.trim();
        if !trimmed.is_empty() {
            println!("cargo:rerun-if-changed={trimmed}");
            let bytes = fs::read(trimmed)
                .unwrap_or_else(|e| panic!("failed to read FTLNAV_INSTALLER_PAYLOAD_ZIP={trimmed}: {e}"));
            let digest = hex::encode(Sha256::digest(&bytes));
            fs::write(&payload_out, &bytes).expect("write embedded_payload.zip");
            fs::write(&sha_out, &digest).expect("write embedded_payload_sha256.txt");
            return;
        }
    }

    // Empty stub payload for regular `cargo test --workspace` runs when no release zip is staged.
    fs::write(&payload_out, []).expect("write empty embedded_payload.zip");
    fs::write(&sha_out, "").expect("write empty embedded_payload_sha256.txt");
}

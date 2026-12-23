fn main() {
    voice_placeholders();
    tauri_build::build()
}

/// Stands empty files where the voice engine goes, when it was not built.
///
/// Tauri refuses to compile when a file the bundle lists is missing, and this
/// one takes a C++ compiler to make. With these, `cargo test` and `cargo check`
/// need nothing new: the app sees that they are empty and says that voice
/// messages will not be written down (voice_text.rs). The packages never carry
/// one: scripts/pack.mjs and the `prebuild` step both stop first.
fn voice_placeholders() {
    let exe = if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") { ".exe" } else { "" };
    let dir = std::path::Path::new("../target/release");
    for name in ["coucou-voice", "coucou-voice-basic"] {
        let path = dir.join(format!("{name}{exe}"));
        if !path.exists() {
            let _ = std::fs::create_dir_all(dir);
            let _ = std::fs::write(path, []);
        }
    }
}

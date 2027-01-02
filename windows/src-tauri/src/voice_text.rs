// Writing down a voice message on this machine — the twin of
// VoiceTranscriber.swift.
//
// The Mac has a recogniser of its own. Windows and Linux have none that works
// offline in Portuguese, so Notchy brings one: `coucou-voice`, a program of
// its own beside the app (windows/voice), and the model it reads, fetched once
// into the app's folder. The audio never leaves the machine: the only thing
// that crosses the network is that model coming in.
//
// Everything here ends. A download that stalls, a program that hangs or a
// model that broke on disk each become an answer, so the card always has
// something to say under the player (core/voiceQueue.ts asks again).

use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::LazyLock;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::{log, platform, settings};

/// What the engine hears in: 16 bits, mono, 16 kHz.
const BYTES_PER_SECOND: u64 = 16_000 * 2;

/// A program this small is a placeholder build.rs left so the app could be
/// built without a C++ compiler.
const REAL_ENGINE: u64 = 500_000;

/// Silence from the server for this long is a dead connection.
const STALLED: Duration = Duration::from_secs(30);

/// What came of it. `InboxAudio`'s words, and what the queue does with each:
/// a "failed" is worth asking again, an "unavailable" is not.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Heard {
    Words {
        text: String,
        /// The language it is in, when the engine could tell.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        lang: Option<String>,
    },
    NoSpeech,
    Failed,
    Unavailable,
}

// ── The models ────────────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct Model {
    file: String,
    url: String,
    bytes: u64,
    sha256: String,
}

#[derive(Deserialize)]
struct Models {
    speech: Model,
    detector: Model,
}

/// The one list of them, which scripts/check-voice.mjs reads too. Each address
/// carries the version it was published under, so what is there cannot change,
/// and the hash says it did not.
static MODELS: LazyLock<Models> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../voice/models.json")).expect("voice/models.json")
});

/// One at a time: two messages arriving together share the download, and the
/// machine is never asked to write down two at once.
static TURN: LazyLock<tokio::sync::Mutex<()>> = LazyLock::new(|| tokio::sync::Mutex::new(()));

fn model_dir() -> PathBuf {
    settings::local_dir().join("voice")
}

fn is_whole(path: &Path, model: &Model) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.len() == model.bytes)
}

fn sha256_of(path: &Path) -> std::io::Result<String> {
    let mut file = std::fs::File::open(path)?;
    let mut hash = Sha256::new();
    let mut block = vec![0; 1 << 20];
    loop {
        let n = file.read(&mut block)?;
        if n == 0 {
            break;
        }
        hash.update(&block[..n]);
    }
    Ok(hash.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

async fn matches_hash(path: PathBuf, wanted: String) -> bool {
    tokio::task::spawn_blocking(move || sha256_of(&path).is_ok_and(|got| got == wanted))
        .await
        .unwrap_or(false)
}

/// The model on disk, fetched when it is not there yet.
async fn model_file(model: &Model, dir: &Path) -> Result<PathBuf, String> {
    let path = dir.join(&model.file);
    if is_whole(&path, model) {
        return Ok(path);
    }
    platform::ensure_private_dir(&settings::local_dir())
        .and_then(|()| std::fs::create_dir_all(dir))
        .map_err(|e| format!("no folder for it: {e}"))?;
    let part = dir.join(format!("{}.part", model.file));
    download(model, &part).await?;
    if !is_whole(&part, model) || !matches_hash(part.clone(), model.sha256.clone()).await {
        // Kept, it would be resumed for ever.
        let _ = std::fs::remove_file(&part);
        return Err("what came is not the file it should be".into());
    }
    std::fs::rename(&part, &path).map_err(|e| format!("could not keep it: {e}"))?;
    Ok(path)
}

/// Fetches into `part`, going on from what an earlier try left there.
async fn download(model: &Model, part: &Path) -> Result<(), String> {
    let have = std::fs::metadata(part).map_or(0, |m| m.len());
    if have == model.bytes {
        return Ok(());
    }
    let have = if have > model.bytes { 0 } else { have };
    let client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| e.to_string())?;
    let mut request = client.get(&model.url);
    if have > 0 {
        request = request.header("Range", format!("bytes={have}-"));
    }
    let mut response = tokio::time::timeout(STALLED, request.send())
        .await
        .map_err(|_| "the server did not answer".to_string())?
        .map_err(|e| format!("no connection: {}", e.without_url()))?;
    let status = response.status().as_u16();
    if status != 200 && status != 206 {
        return Err(format!("the server answered {status}"));
    }
    // A plain 200 is the whole file again, from its first byte.
    let going_on = status == 206 && have > 0;
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .append(going_on)
        .truncate(!going_on)
        .open(part)
        .map_err(|e| format!("could not write it: {e}"))?;
    let mut total = if going_on { have } else { 0 };
    loop {
        let chunk = tokio::time::timeout(STALLED, response.chunk())
            .await
            .map_err(|_| "the download stalled".to_string())?
            .map_err(|e| format!("the download broke: {}", e.without_url()))?;
        let Some(chunk) = chunk else { break };
        total += chunk.len() as u64;
        if total > model.bytes {
            return Err("more came than the file has".into());
        }
        file.write_all(&chunk).map_err(|e| format!("could not write it: {e}"))?;
    }
    file.flush().map_err(|e| format!("could not write it: {e}"))
}

async fn both_models(dir: &Path) -> Result<(PathBuf, PathBuf), String> {
    let missing = !is_whole(&dir.join(&MODELS.speech.file), &MODELS.speech);
    if missing {
        log::line(format!("voice: fetching the speech model, {} MB, once", MODELS.speech.bytes / 1_000_000));
    }
    let began = Instant::now();
    let detector = model_file(&MODELS.detector, dir).await?;
    let speech = model_file(&MODELS.speech, dir).await?;
    if missing {
        log::line(format!("voice: speech model ready in {} s", began.elapsed().as_secs()));
    }
    Ok((speech, detector))
}

// ── The program ───────────────────────────────────────────────────────────────

/// `coucou-voice` needs AVX2, which PCs have had since about 2015. The other
/// one runs on anything, several times slower.
fn has_avx2() -> bool {
    #[cfg(target_arch = "x86_64")]
    {
        std::arch::is_x86_feature_detected!("avx2")
            && std::arch::is_x86_feature_detected!("fma")
            && std::arch::is_x86_feature_detected!("f16c")
            && std::arch::is_x86_feature_detected!("bmi2")
    }
    #[cfg(not(target_arch = "x86_64"))]
    {
        true
    }
}

fn engine_names(avx2: bool) -> &'static [&'static str] {
    if avx2 { &["coucou-voice", "coucou-voice-basic"] } else { &["coucou-voice-basic"] }
}

/// Where the installers put it, then where `tauri dev` finds the one the
/// pre-build step made — the same places as the relay (hooks.rs).
fn engine_dirs(resources: Option<PathBuf>) -> Vec<PathBuf> {
    let mut dirs: Vec<PathBuf> = resources.into_iter().collect();
    if let Some(beside) = std::env::current_exe().ok().and_then(|exe| exe.parent().map(Path::to_path_buf)) {
        dirs.push(beside.join("../release"));
        dirs.push(beside);
    }
    dirs
}

fn engines(dirs: &[PathBuf], avx2: bool) -> Vec<PathBuf> {
    engine_names(avx2)
        .iter()
        .filter_map(|name| {
            let file = format!("{name}{}", std::env::consts::EXE_SUFFIX);
            dirs.iter()
                .map(|dir| dir.join(&file))
                .find(|path| std::fs::metadata(path).is_ok_and(|m| m.len() > REAL_ENGINE))
        })
        .collect()
}

/// How long a program may take before it counts as hung: ten times what it is
/// listening to, and never under five minutes.
fn patience(audio_bytes: usize) -> Duration {
    Duration::from_secs((audio_bytes as u64 / BYTES_PER_SECOND * 10).max(300))
}

#[derive(Debug, PartialEq, Eq)]
enum Stopped {
    /// It said why and left.
    Said(String),
    /// It died, was killed or never started: the other build may do better.
    Died(String),
}

fn listen(
    engine: &Path,
    models: &(PathBuf, PathBuf),
    lang: &str,
    audio: Vec<u8>,
    limit: Duration,
) -> Result<Heard, Stopped> {
    let mut command = Command::new(engine);
    command
        .arg("--model").arg(&models.0)
        .arg("--vad").arg(&models.1)
        .args(["--lang", lang])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let mut child = platform::in_the_background(&mut command)
        .spawn()
        .map_err(|e| Stopped::Died(format!("did not start: {e}")))?;

    // Each pipe on a thread of its own: one that fills up would otherwise stop
    // both sides for good.
    let mut stdin = child.stdin.take().expect("piped");
    let writer = std::thread::spawn(move || {
        // Refused once the program is gone, which the exit code then says.
        let _ = stdin.write_all(&audio);
    });
    let mut stdout = child.stdout.take().expect("piped");
    let mut stderr = child.stderr.take().expect("piped");
    let out = std::thread::spawn(move || {
        let mut all = String::new();
        let _ = stdout.read_to_string(&mut all);
        all
    });
    let err = std::thread::spawn(move || {
        let mut all = Vec::new();
        let _ = stderr.read_to_end(&mut all);
        String::from_utf8_lossy(&all).into_owned()
    });

    let began = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break Some(status),
            Ok(None) if began.elapsed() < limit => std::thread::sleep(Duration::from_millis(40)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                break None;
            }
        }
    };
    let _ = writer.join();
    let (out, err) = (out.join().unwrap_or_default(), err.join().unwrap_or_default());
    match status {
        None => Err(Stopped::Died("took too long".into())),
        Some(status) if status.success() => serde_json::from_str(out.trim())
            .map_err(|e| Stopped::Said(format!("an answer that cannot be read: {e}"))),
        Some(status) if status.code() == Some(1) => {
            Err(Stopped::Said(err.lines().last().unwrap_or("no reason given").to_string()))
        }
        Some(status) => Err(Stopped::Died(status.to_string())),
    }
}

// ── What the rest of the app calls ────────────────────────────────────────────

/// How many of the last voice messages say which language to expect.
const REMEMBERED: usize = 9;

fn languages_file(dir: &Path) -> PathBuf {
    dir.join("languages")
}

/// The language the engine is told to expect, for an audio too short to tell:
/// the one most of the last voice messages were in, with the app's own as one
/// more vote and as the one that wins a tie. The engine hears any longer one
/// for itself (windows/voice/src/main.rs), as each language on the Mac does
/// (SpokenLanguage.swift).
fn expected(heard: &str, app: &str) -> String {
    let app = language(app);
    let votes = |lang: &str| heard.split_whitespace().filter(|l| *l == lang).count() + usize::from(lang == app);
    heard
        .split_whitespace()
        .fold(app, |best, lang| if votes(lang) > votes(best) { lang } else { best })
        .to_string()
}

/// The list with one more in it, and the oldest gone once it is full.
fn remembering(heard: &str, lang: &str) -> String {
    let mut all: Vec<&str> = heard.split_whitespace().collect();
    all.push(lang);
    all[all.len().saturating_sub(REMEMBERED)..].join(" ")
}

/// The app's own language, in the engine's words.
fn language(asked: &str) -> &'static str {
    match asked.get(..2).map(str::to_ascii_lowercase).as_deref() {
        Some("pt") => "pt",
        Some("es") => "es",
        Some("en") => "en",
        _ => "auto",
    }
}

/// What is said in `audio`, raw PCM in the shape above. `resources` is the
/// app's own folder of files, where the installers put the program.
pub async fn write_down(resources: Option<PathBuf>, audio: Vec<u8>, lang: &str) -> Heard {
    let engines = engines(&engine_dirs(resources), has_avx2());
    if engines.is_empty() {
        static SAID: AtomicBool = AtomicBool::new(false);
        if !SAID.swap(true, Ordering::Relaxed) {
            log::line("voice: coucou-voice is not here, voice messages play and are not written down");
        }
        return Heard::Unavailable;
    }
    if audio.len() < 2 {
        return Heard::Failed;
    }

    let _turn = TURN.lock().await;
    let dir = model_dir();
    let models = match both_models(&dir).await {
        Ok(models) => models,
        Err(why) => {
            log::line(format!("voice: no speech model: {why}"));
            return Heard::Failed;
        }
    };

    let seconds = audio.len() as u64 / BYTES_PER_SECOND;
    let limit = patience(audio.len());
    let heard_before = std::fs::read_to_string(languages_file(&dir)).unwrap_or_default();
    let expect = expected(&heard_before, lang);
    let began = Instant::now();
    for engine in engines {
        let (program, files, lang, audio) =
            (engine.clone(), models.clone(), expect.clone(), audio.clone());
        let answer = tokio::task::spawn_blocking(move || listen(&program, &files, &lang, audio, limit))
            .await
            .unwrap_or_else(|e| Err(Stopped::Died(e.to_string())));
        let name = engine.file_name().unwrap_or_default().to_string_lossy().into_owned();
        match answer {
            Ok(heard) => {
                // How long, and never what: the words are the sender's.
                log::line(format!("voice: {seconds} s of audio in {:.1} s ({name})", began.elapsed().as_secs_f32()));
                if let Heard::Words { lang: Some(lang), .. } = &heard {
                    // Forgotten if it cannot be written: the app's own will do.
                    let _ = std::fs::write(languages_file(&dir), remembering(&heard_before, lang));
                }
                return heard;
            }
            Err(Stopped::Said(why)) => {
                log::line(format!("voice: {name} gave up: {why}"));
                forget_broken_models(&dir).await;
                return Heard::Failed;
            }
            Err(Stopped::Died(why)) => log::line(format!("voice: {name} stopped: {why}")),
        }
    }
    Heard::Failed
}

/// A model that went bad on disk is fetched again at the next try.
async fn forget_broken_models(dir: &Path) {
    for model in [&MODELS.speech, &MODELS.detector] {
        let path = dir.join(&model.file);
        if path.exists() && !matches_hash(path.clone(), model.sha256.clone()).await {
            log::line(format!("voice: {} is broken, it will be fetched again", model.file));
            let _ = std::fs::remove_file(path);
        }
    }
}

/// Fetches the model ahead of the first voice message, once somebody has an
/// account that can receive one. A minute after it connects, so it does not
/// compete with the app starting; if it fails, the first message fetches it.
pub async fn prepare(resources: Option<PathBuf>) {
    static ASKED: AtomicBool = AtomicBool::new(false);
    if ASKED.swap(true, Ordering::Relaxed) {
        return;
    }
    if engines(&engine_dirs(resources), has_avx2()).is_empty() {
        return;
    }
    tokio::time::sleep(Duration::from_secs(60)).await;
    let _turn = TURN.lock().await;
    if let Err(why) = both_models(&model_dir()).await {
        log::line(format!("voice: no speech model yet: {why}"));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("notchy-voice-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn block_on<T>(future: impl std::future::Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(future)
    }

    #[test]
    fn the_models_are_pinned() {
        for model in [&MODELS.speech, &MODELS.detector] {
            assert!(model.url.starts_with("https://huggingface.co/"), "{}", model.url);
            assert!(!model.url.contains("/main/"), "a version, not whatever is newest: {}", model.url);
            assert!(model.url.ends_with(&model.file));
            assert_eq!(model.sha256.len(), 64);
            assert!(model.bytes > 0);
        }
    }

    #[test]
    fn answers_in_the_shape_the_card_reads() {
        let json = |heard: &Heard| serde_json::to_string(heard).unwrap();
        assert_eq!(json(&Heard::Words { text: "oi".into(), lang: None }), r#"{"kind":"words","text":"oi"}"#);
        assert_eq!(json(&Heard::NoSpeech), r#"{"kind":"noSpeech"}"#);
        assert_eq!(json(&Heard::Failed), r#"{"kind":"failed"}"#);
        assert_eq!(json(&Heard::Unavailable), r#"{"kind":"unavailable"}"#);
        // And the shape the program answers in is the same one.
        assert_eq!(serde_json::from_str::<Heard>(r#"{"kind":"noSpeech"}"#).unwrap(), Heard::NoSpeech);
        assert_eq!(
            serde_json::from_str::<Heard>(r#"{"kind":"words","text":"oi","lang":"pt"}"#).unwrap(),
            Heard::Words { text: "oi".into(), lang: Some("pt".into()) }
        );
    }

    #[test]
    fn a_placeholder_is_not_an_engine() {
        let dir = scratch("engines");
        let file = |name: &str| dir.join(format!("{name}{}", std::env::consts::EXE_SUFFIX));
        let real = vec![0u8; REAL_ENGINE as usize + 1];
        std::fs::write(file("coucou-voice"), b"").unwrap();
        std::fs::write(file("coucou-voice-basic"), b"").unwrap();
        assert!(engines(&[dir.clone()], true).is_empty());
        std::fs::write(file("coucou-voice-basic"), &real).unwrap();
        assert_eq!(engines(&[dir.clone()], true), [file("coucou-voice-basic")]);
        std::fs::write(file("coucou-voice"), &real).unwrap();
        assert_eq!(engines(&[dir.clone()], true), [file("coucou-voice"), file("coucou-voice-basic")]);
        // An older processor never starts the one that would kill it.
        assert_eq!(engines(&[dir.clone()], false), [file("coucou-voice-basic")]);
        // A placeholder in the first folder does not hide the real one.
        let empty = scratch("engines-first");
        std::fs::write(empty.join(file("coucou-voice").file_name().unwrap()), b"").unwrap();
        assert_eq!(engines(&[empty, dir.clone()], true)[0], file("coucou-voice"));
    }

    #[test]
    fn waits_longer_for_longer_audio() {
        assert_eq!(patience(0), Duration::from_secs(300));
        assert_eq!(patience(10 * BYTES_PER_SECOND as usize), Duration::from_secs(300));
        assert_eq!(patience(600 * BYTES_PER_SECOND as usize), Duration::from_secs(6000));
    }

    #[test]
    fn speaks_the_app_s_language() {
        assert_eq!(["pt-BR", "pt", "es", "en-US", "fr", "", "ó"].map(language), ["pt", "pt", "es", "en", "auto", "auto", "auto"]);
    }

    #[test]
    fn expects_the_language_people_speak() {
        assert_eq!(expected("", "en"), "en");
        assert_eq!(expected("", "fr"), "auto");
        // One audio in another language is not a habit yet, two are.
        assert_eq!(expected("pt", "en"), "en");
        assert_eq!(expected("pt pt", "en"), "pt");
        assert_eq!(expected("pt pt en pt", "en"), "pt");
        assert_eq!(expected("pt pt en pt", "pt-BR"), "pt");
        assert_eq!(expected("en", "pt-BR"), "pt");
        assert_eq!(remembering("", "pt"), "pt");
        assert_eq!(remembering("en pt", "pt"), "en pt pt");
        assert_eq!(remembering("en pt pt pt pt pt pt pt pt", "es"), "pt pt pt pt pt pt pt pt es");
    }

    #[test]
    fn hashes_a_file() {
        let path = scratch("hash").join("abc");
        std::fs::write(&path, b"abc").unwrap();
        assert_eq!(
            sha256_of(&path).unwrap(),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    /// A server for one answer, and what it was asked.
    fn serve(answer: &'static str) -> (String, std::thread::JoinHandle<String>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/m.bin", listener.local_addr().unwrap());
        let asked = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut seen = Vec::new();
            let mut block = [0; 1024];
            while !seen.windows(4).any(|w| w == b"\r\n\r\n") {
                let n = stream.read(&mut block).unwrap();
                seen.extend_from_slice(&block[..n]);
            }
            stream.write_all(answer.as_bytes()).unwrap();
            String::from_utf8(seen).unwrap().to_lowercase()
        });
        (url, asked)
    }

    /// "abcdef", as a model.
    fn letters(url: String) -> Model {
        Model {
            file: "m.bin".into(),
            url,
            bytes: 6,
            sha256: "bef57ec7f53a6d40beb640a780a639c83bc29ac8a9816f1fc6c5c6dcd93c4721".into(),
        }
    }

    #[test]
    fn goes_on_with_a_download_that_was_cut() {
        let dir = scratch("resume");
        std::fs::write(dir.join("m.bin.part"), b"abc").unwrap();
        let (url, asked) = serve("HTTP/1.1 206 Partial Content\r\nContent-Length: 3\r\nConnection: close\r\n\r\ndef");
        let path = block_on(model_file(&letters(url), &dir)).unwrap();
        assert_eq!(std::fs::read(path).unwrap(), b"abcdef");
        assert!(asked.join().unwrap().contains("range: bytes=3-"));
        assert!(!dir.join("m.bin.part").exists());
    }

    #[test]
    fn starts_over_when_the_server_does() {
        let dir = scratch("restart");
        std::fs::write(dir.join("m.bin.part"), b"zzz").unwrap();
        let (url, _) = serve("HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\nabcdef");
        let path = block_on(model_file(&letters(url), &dir)).unwrap();
        assert_eq!(std::fs::read(path).unwrap(), b"abcdef");
    }

    #[test]
    fn never_keeps_a_file_that_is_not_the_one() {
        let dir = scratch("wrong");
        let (url, _) = serve("HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\nabcdeX");
        assert!(block_on(model_file(&letters(url), &dir)).is_err());
        assert!(!dir.join("m.bin").exists() && !dir.join("m.bin.part").exists());
        // Refused by the server, what was already here stays for the next try.
        std::fs::write(dir.join("m.bin.part"), b"abc").unwrap();
        let (url, _) = serve("HTTP/1.1 503 Busy\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        assert_eq!(block_on(model_file(&letters(url), &dir)).unwrap_err(), "the server answered 503");
        assert_eq!(std::fs::read(dir.join("m.bin.part")).unwrap(), b"abc");
    }

    #[cfg(unix)]
    mod programs {
        use super::*;
        use std::os::unix::fs::PermissionsExt;

        fn script(dir: &Path, body: &str) -> PathBuf {
            let path = dir.join("engine");
            std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
            path
        }

        fn run(name: &str, body: &str, limit: Duration) -> Result<Heard, Stopped> {
            let models = (PathBuf::from("/m"), PathBuf::from("/v"));
            // More than a pipe holds, so a program that does not read it shows.
            listen(&script(&scratch(name), body), &models, "pt", vec![7; 300_000], limit)
        }

        const LONG: Duration = Duration::from_secs(20);

        #[test]
        fn hands_over_the_audio_and_takes_the_words() {
            let body = r#"n=$(wc -c | tr -d ' '); echo "{\"kind\":\"words\",\"text\":\"$n $*\"}""#;
            assert_eq!(
                run("words", body, LONG).unwrap(),
                Heard::Words { text: "300000 --model /m --vad /v --lang pt".into(), lang: None }
            );
        }

        #[test]
        fn a_program_that_says_no_and_one_that_dies() {
            assert_eq!(run("no", "echo why >&2; exit 1", LONG), Err(Stopped::Said("why".into())));
            assert!(matches!(run("dies", "kill -ILL $$", LONG), Err(Stopped::Died(_))));
            assert!(matches!(run("chatter", "echo hello", LONG), Err(Stopped::Said(_))));
        }

        #[test]
        fn a_program_that_hangs_is_ended() {
            let began = Instant::now();
            let got = run("hangs", "exec sleep 30", Duration::from_millis(300));
            assert_eq!(got, Err(Stopped::Died("took too long".into())));
            assert!(began.elapsed() < Duration::from_secs(10));
        }
    }
}

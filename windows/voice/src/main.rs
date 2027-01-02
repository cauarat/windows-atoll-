// coucou-voice: a voice message in, its words out.
//
//   coucou-voice --model <whisper.bin> --vad <silero.bin> --lang pt < audio
//
// The audio is raw PCM on stdin: 16 bits, little endian, mono, 16 kHz. The
// answer is one line of JSON on stdout:
//
//   {"kind":"words","text":"…","lang":"pt"}    what was said, and in what
//   {"kind":"noSpeech"}                        nobody speaks in it
//
// `--lang` is the language to expect, and not an order: told to write English,
// the engine does not write down Portuguese, it translates it, badly. So it
// listens for the language first and goes by `--lang` only when it cannot
// tell, as with a lone "oi". `lang` is only in the answer when it could.
//
// Anything else, a bad model or an audio that cannot be read, is a line on
// stderr and an exit code that is not 0.
//
// Nothing is written to disk and nothing leaves the machine: there is no
// network code in here.

use std::io::{Read, Write};
use std::process::ExitCode;

use whisper_rs::{
    get_lang_str, install_logging_hooks, FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters,
    WhisperVadContext, WhisperVadContextParams,
};

const SAMPLE_RATE: usize = 16_000;

/// The detector answers for each 32 ms. Eleven of them, about a third of a
/// second, is the shortest "sim" people send. Under that it is a click, a
/// notification sound or a breath, and the engine would make up a sentence
/// for it: that is what it does with audio that has no words.
const SPEECH_FRAMES: usize = 11;
const SPEECH_PROBABILITY: f32 = 0.5;

/// How sure the engine has to be of a language to be believed. Whole sentences
/// get over 0.9; one or two words in Portuguese may get 0.48 for English.
const CERTAIN: f32 = 0.6;

struct Args {
    model: String,
    vad: String,
    lang: String,
}

fn main() -> ExitCode {
    match run() {
        Ok(line) => {
            let mut out = std::io::stdout();
            if writeln!(out, "{line}").and_then(|()| out.flush()).is_err() {
                return ExitCode::from(1);
            }
            ExitCode::SUCCESS
        }
        Err(why) => {
            eprintln!("coucou-voice: {why}");
            ExitCode::from(1)
        }
    }
}

fn run() -> Result<String, String> {
    let args = parse_args(std::env::args().skip(1))?;
    lower_priority();
    // Without this the engine narrates its loading on stderr.
    install_logging_hooks();

    let mut raw = Vec::new();
    std::io::stdin().lock().read_to_end(&mut raw).map_err(|e| format!("no audio: {e}"))?;
    let samples = pcm_to_f32(&raw);
    if samples.is_empty() {
        return Err("no audio".into());
    }

    let threads = thread_count(std::thread::available_parallelism().map_or(1, |n| n.get()));
    if !somebody_speaks(&args.vad, &samples, threads)? {
        return Ok(no_speech());
    }
    let (text, lang) = words(&args, &samples, threads)?;
    Ok(if text.is_empty() { no_speech() } else { answer(&text, lang) })
}

fn parse_args(mut given: impl Iterator<Item = String>) -> Result<Args, String> {
    let (mut model, mut vad, mut lang) = (None, None, None);
    while let Some(name) = given.next() {
        let slot = match name.as_str() {
            "--model" => &mut model,
            "--vad" => &mut vad,
            "--lang" => &mut lang,
            other => return Err(format!("unknown argument {other}")),
        };
        *slot = Some(given.next().ok_or_else(|| format!("{name} needs a value"))?);
    }
    Ok(Args {
        model: model.ok_or("--model is missing")?,
        vad: vad.ok_or("--vad is missing")?,
        lang: lang.unwrap_or_else(|| "auto".into()),
    })
}

fn answer(text: &str, lang: Option<&str>) -> String {
    match lang {
        Some(lang) => serde_json::json!({ "kind": "words", "text": text, "lang": lang }).to_string(),
        None => serde_json::json!({ "kind": "words", "text": text }).to_string(),
    }
}

fn no_speech() -> String {
    serde_json::json!({ "kind": "noSpeech" }).to_string()
}

fn pcm_to_f32(raw: &[u8]) -> Vec<f32> {
    raw.chunks_exact(2).map(|b| f32::from(i16::from_le_bytes([b[0], b[1]])) / 32768.0).collect()
}

/// Half the cores, so the machine stays usable while a long one is written
/// down, and never more than six: past that the engine gains nothing.
fn thread_count(cores: usize) -> i32 {
    match cores {
        0 | 1 => 1,
        2..=5 => 2,
        n => (n / 2).min(6) as i32,
    }
}

fn somebody_speaks(model: &str, samples: &[f32], threads: i32) -> Result<bool, String> {
    let mut params = WhisperVadContextParams::new();
    params.set_n_threads(threads);
    params.set_use_gpu(false);
    let mut detector =
        WhisperVadContext::new(model, params).map_err(|e| format!("speech detector: {e}"))?;
    detector.detect_speech(samples).map_err(|e| format!("speech detector: {e}"))?;
    Ok(enough_speech(detector.probabilities()))
}

fn enough_speech(probabilities: &[f32]) -> bool {
    probabilities.iter().filter(|p| **p > SPEECH_PROBABILITY).count() >= SPEECH_FRAMES
}

/// The language that is spoken, when it is certain which.
fn spoken(probabilities: &[f32]) -> Option<usize> {
    let (id, sure) = probabilities.iter().copied().enumerate().max_by(|a, b| a.1.total_cmp(&b.1))?;
    (sure >= CERTAIN).then_some(id)
}

/// What is said, and the language it is in when the engine could tell.
fn words(args: &Args, samples: &[f32], threads: i32) -> Result<(String, Option<&'static str>), String> {
    let mut params = WhisperContextParameters::default();
    params.use_gpu(false);
    let context = WhisperContext::new_with_params(&args.model, params)
        .map_err(|e| format!("speech model: {e}"))?;
    let mut state = context.create_state().map_err(|e| format!("speech model: {e}"))?;

    let mut how = FullParams::new(SamplingStrategy::Greedy { best_of: 1 });
    how.set_translate(false);
    how.set_n_threads(threads);
    // Each half minute stands alone, so one bad stretch does not echo through
    // the rest of a long message.
    how.set_no_context(true);
    how.set_suppress_blank(true);
    // No "(música)" and no "[risos]": only what is said.
    how.set_suppress_nst(true);
    how.set_print_special(false);
    how.set_print_progress(false);
    how.set_print_realtime(false);
    how.set_print_timestamps(false);

    // The engine wants at least a second; a short "ok" is padded with silence.
    let padded;
    let audio = if samples.len() < SAMPLE_RATE + SAMPLE_RATE / 4 {
        let mut longer = samples.to_vec();
        longer.resize(SAMPLE_RATE + SAMPLE_RATE / 4, 0.0);
        padded = longer;
        &padded[..]
    } else {
        samples
    };
    state.pcm_to_mel(audio, threads as usize).map_err(|e| format!("the audio: {e}"))?;
    let (_, probabilities) =
        state.lang_detect(0, threads as usize).map_err(|e| format!("the language: {e}"))?;
    let lang = spoken(&probabilities).and_then(|id| get_lang_str(id as i32));
    how.set_language(lang.or((args.lang != "auto").then_some(args.lang.as_str())));
    state.full(how, audio).map_err(|e| format!("the engine stopped: {e}"))?;

    let mut text = String::new();
    for segment in state.as_iter() {
        text.push_str(&segment.to_str_lossy().map_err(|e| format!("the text: {e}"))?);
        text.push(' ');
    }
    Ok((tidy(&text), lang))
}

/// One paragraph with single spaces, the way the Mac writes it.
fn tidy(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Behind whatever the person is doing. Windows gets it from the app, which
/// starts this process with a lower priority class.
fn lower_priority() {
    #[cfg(unix)]
    // SAFETY: nice only changes this process's own scheduling.
    unsafe {
        libc::nice(10);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Result<Args, String> {
        parse_args(list.iter().map(ToString::to_string))
    }

    #[test]
    fn reads_its_arguments() {
        let a = args(&["--model", "m", "--vad", "v", "--lang", "pt"]).unwrap();
        assert_eq!((a.model.as_str(), a.vad.as_str(), a.lang.as_str()), ("m", "v", "pt"));
        assert_eq!(args(&["--model", "m", "--vad", "v"]).unwrap().lang, "auto");
        assert!(args(&["--model", "m"]).is_err());
        assert!(args(&["--model"]).is_err());
        assert!(args(&["--model", "m", "--vad", "v", "--gpu", "1"]).is_err());
    }

    #[test]
    fn answers_in_one_line() {
        assert_eq!(no_speech(), r#"{"kind":"noSpeech"}"#);
        assert_eq!(answer("Oi", None), r#"{"kind":"words","text":"Oi"}"#);
        let line = answer("Ela disse \"oi\"\ne saiu", Some("pt"));
        assert!(!line.contains('\n'));
        let back: serde_json::Value = serde_json::from_str(&line).unwrap();
        assert_eq!(back["kind"], "words");
        assert_eq!(back["text"], "Ela disse \"oi\"\ne saiu");
        assert_eq!(back["lang"], "pt");
    }

    #[test]
    fn reads_sixteen_bit_samples() {
        assert_eq!(pcm_to_f32(&[0, 0, 0, 0x80, 0xFF, 0x7F]), [0.0, -1.0, 32767.0 / 32768.0]);
        // Half a sample at the end is dropped, not read past.
        assert_eq!(pcm_to_f32(&[0, 0, 1]), [0.0]);
    }

    #[test]
    fn a_click_is_not_speech() {
        assert!(!enough_speech(&[]));
        assert!(!enough_speech(&[0.04; 300]));
        assert!(!enough_speech(&[0.9; SPEECH_FRAMES - 1]));
        assert!(enough_speech(&[0.9; SPEECH_FRAMES]));
    }

    #[test]
    fn a_language_has_to_be_certain() {
        // Measured with this model, for en, es and pt: a sentence, "Bom dia",
        // and "Sim, pode ser".
        assert_eq!(spoken(&[0.01, 0.04, 0.92]), Some(2));
        assert_eq!(spoken(&[0.48, 0.17, 0.05]), None);
        assert_eq!(spoken(&[0.22, 0.06, 0.38]), None);
        assert_eq!(spoken(&[]), None);
    }

    #[test]
    fn leaves_half_the_machine_alone() {
        assert_eq!([0, 1, 2, 4, 6, 8, 12, 32].map(thread_count), [1, 1, 2, 2, 3, 4, 6, 6]);
    }

    #[test]
    fn writes_one_paragraph() {
        assert_eq!(tidy("  Oi, tudo bem? \n  Sim. "), "Oi, tudo bem? Sim.");
        assert_eq!(tidy(" \n "), "");
    }
}

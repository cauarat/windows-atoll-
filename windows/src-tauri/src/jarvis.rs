// Jarvis — the network half of JarvisClient.swift.
//
// Jarvis runs on this same machine, one per computer, and answers nobody else.
// The front end does the asking (`windows/src/core/jarvisStore.ts`); it asks
// through here because a page's own request carries an `Origin`, and Jarvis
// takes only one without it as coming from the machine itself. No credentials
// either: nothing here signs in to anything.
//
// Nothing runs on its own. With the switch off, not one request leaves; and on
// a computer that was not given him, nothing here asks at all (`allowed`).

use std::path::Path;
use std::sync::LazyLock;
use std::time::Duration;

/// Where each machine's Jarvis listens.
const HOME: &str = "http://127.0.0.1:8420";
/// `/api/tool` drives a browser: an audit takes minutes.
const TOOL_TIMEOUT: Duration = Duration::from_secs(300);
const POST_TIMEOUT: Duration = Duration::from_secs(60);
const GET_TIMEOUT: Duration = Duration::from_secs(25);
/// Whether anything changed: he says at once, or, told the last mark, holds the
/// question for up to 25 seconds until something does.
const PULSE: &str = "/api/pulso";
const PULSE_TIMEOUT: Duration = Duration::from_secs(5);
const LISTEN_TIMEOUT: Duration = Duration::from_secs(40);

/// The questions the notices are made of, and nothing else of Jarvis's.
const READS: [&str; 10] = [
    "/api/graph", "/api/novos", "/api/erros", "/api/mascaras", "/api/acompanhamentos", "/api/assinatura",
    "/api/automacoes", "/api/rastreio", "/api/whatsapp_job", "/api/feitos",
];
/// What a button on a card, or the switch in Settings, may ask him to do.
const WRITES: [&str; 4] = ["/api/tool", "/api/abrir_ficha", "/api/automacoes", "/api/whatsapp_job"];

/// He is only on the computers that have this file, next to settings.json. What
/// is in it does not matter. The app never writes it, and neither installing nor
/// updating touches that folder, so whoever has it keeps it.
const PERMIT: &str = "jarvis-on";

/// Read once, as the app opens.
static ALLOWED: LazyLock<bool> = LazyLock::new(|| permitted(&crate::platform::config_dir()));

fn permitted(dir: &Path) -> bool {
    dir.join(PERMIT).is_file()
}

/// Whether this computer has Jarvis at all: without him nothing in the app
/// shows him, and nothing is asked.
pub fn allowed() -> bool {
    *ALLOWED
}

static HTTP: LazyLock<reqwest::Client> = LazyLock::new(|| {
    reqwest::Client::builder()
        // This machine's own: a company proxy has no business in between, and
        // an answer that points elsewhere is not followed there.
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .unwrap_or_default()
});

/// `NOTCHY_JARVIS_ADDRESS`, for trying this against a stand-in, or his own.
fn base() -> String {
    std::env::var("NOTCHY_JARVIS_ADDRESS")
        .ok()
        .map(|a| a.trim().trim_end_matches('/').to_string())
        .filter(|a| a.starts_with("http://") || a.starts_with("https://"))
        .unwrap_or_else(|| HOME.to_string())
}

/// Where to ask, and `None` on a computer that was not given him.
fn home() -> Option<String> {
    allowed().then(base)
}

/// The page his "Open Jarvis" opens.
#[tauri::command]
pub fn jarvis_address() -> String {
    base()
}

/// How long a question may take, and `None` for one that is not asked.
fn patience(path: &str) -> Option<Duration> {
    if READS.contains(&path) {
        return Some(GET_TIMEOUT);
    }
    let rest = path.strip_prefix(PULSE)?;
    if rest.is_empty() {
        return Some(PULSE_TIMEOUT);
    }
    let mark = rest.strip_prefix("?desde=")?;
    let is_mark = !mark.is_empty() && mark.len() <= 64 && mark.bytes().all(|b| b.is_ascii_alphanumeric());
    is_mark.then_some(LISTEN_TIMEOUT)
}

#[tauri::command]
pub async fn jarvis_get(path: String) -> Result<String, String> {
    get(home(), &path).await
}

async fn get(home: Option<String>, path: &str) -> Result<String, String> {
    let home = home.ok_or("not on this computer")?;
    let timeout = patience(path).ok_or("unknown question")?;
    answer(HTTP.get(format!("{home}{path}")).timeout(timeout)).await
}

#[tauri::command]
pub async fn jarvis_post(path: String, body: serde_json::Value) -> Result<String, String> {
    post(home(), &path, &body).await
}

async fn post(home: Option<String>, path: &str, body: &serde_json::Value) -> Result<String, String> {
    let home = home.ok_or("not on this computer")?;
    if !WRITES.contains(&path) {
        return Err("unknown action".into());
    }
    let timeout = if path == "/api/tool" { TOOL_TIMEOUT } else { POST_TIMEOUT };
    answer(HTTP.post(format!("{home}{path}")).timeout(timeout).json(body)).await
}

async fn answer(request: reqwest::RequestBuilder) -> Result<String, String> {
    let response = request.send().await.map_err(|_| "unreachable".to_string())?;
    let status = response.status();
    if !status.is_success() {
        return Err(format!("refused {}", status.as_u16()));
    }
    response.text().await.map_err(|_| "unreachable".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{ErrorKind, Read, Write};
    use std::net::TcpListener;

    #[test]
    fn only_the_known_questions_are_asked() {
        let home = || Some("http://127.0.0.1:9".to_string());
        let nothing = serde_json::json!({});
        tauri::async_runtime::block_on(async {
            assert_eq!(get(home(), "/api/tool").await, Err("unknown question".into()));
            assert_eq!(get(home(), "/api/graph/../chat").await, Err("unknown question".into()));
            assert_eq!(get(home(), "/api/pulso?desde=a&x=/chat").await, Err("unknown question".into()));
            assert_eq!(post(home(), "/api/chat", &nothing).await, Err("unknown action".into()));
            assert_eq!(post(home(), "/api/feitos", &nothing).await, Err("unknown action".into()));
        });
    }

    #[test]
    fn he_is_only_where_the_file_is() {
        let dir = std::env::temp_dir().join(format!("notchy-jarvis-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        assert!(!permitted(&dir), "a folder that is not there");
        std::fs::create_dir_all(dir.join("other")).unwrap();
        std::fs::write(dir.join("settings.json"), "{\"jarvis-on\": true}").unwrap();
        assert!(!permitted(&dir), "the settings do not give him");
        std::fs::write(dir.join(PERMIT), "").unwrap();
        assert!(permitted(&dir), "an empty file is enough");
        std::fs::remove_file(dir.join(PERMIT)).unwrap();
        std::fs::create_dir(dir.join(PERMIT)).unwrap();
        assert!(!permitted(&dir), "a folder of that name is not the file");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn without_the_file_nothing_leaves() {
        let him = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", him.local_addr().unwrap());
        him.set_nonblocking(true).unwrap();
        let nothing = serde_json::json!({});
        let no = || Err("not on this computer".to_string());
        tauri::async_runtime::block_on(async {
            for path in READS.iter().chain([&PULSE, &"/api/pulso?desde=0a1b2c"]) {
                assert_eq!(get(None, path).await, no(), "{path}");
            }
            for path in WRITES {
                assert_eq!(post(None, path, &nothing).await, no(), "{path}");
            }
        });
        assert_eq!(him.accept().unwrap_err().kind(), ErrorKind::WouldBlock, "somebody knocked");

        // The same door, open: he is asked, so the silence above means something.
        him.set_nonblocking(false).unwrap();
        let answering = std::thread::spawn(move || {
            let (mut asked, _) = him.accept().unwrap();
            let mut heard = [0; 1024];
            let n = asked.read(&mut heard).unwrap();
            asked.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}").unwrap();
            String::from_utf8_lossy(&heard[..n]).into_owned()
        });
        let answer = tauri::async_runtime::block_on(get(Some(address), "/api/graph"));
        assert_eq!(answer, Ok("{}".to_string()));
        assert!(answering.join().unwrap().starts_with("GET /api/graph "));
    }

    #[test]
    fn a_question_he_holds_is_waited_for() {
        assert_eq!(patience("/api/graph"), Some(GET_TIMEOUT));
        assert_eq!(patience("/api/pulso"), Some(PULSE_TIMEOUT));
        assert_eq!(patience("/api/pulso?desde=0a1b2c"), Some(LISTEN_TIMEOUT));
        for path in ["/api/pulso?desde=", "/api/pulso/x", "/api/pulsos", "/api/pulso?desde=a%2F", "/api/pulso?x=1"] {
            assert_eq!(patience(path), None, "{path}");
        }
    }
}

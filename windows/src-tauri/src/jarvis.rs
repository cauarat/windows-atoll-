// Jarvis — the network half of JarvisClient.swift.
//
// Jarvis runs on this same machine, one per computer, and answers nobody else.
// The front end does the asking (`windows/src/core/jarvisStore.ts`); it asks
// through here because a page's own request carries an `Origin`, and Jarvis
// takes only one without it as coming from the machine itself. No credentials
// either: nothing here signs in to anything.
//
// Nothing runs on its own. With the switch off, not one request leaves.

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
    let Some(timeout) = patience(&path) else {
        return Err("unknown question".into());
    };
    answer(HTTP.get(format!("{}{path}", base())).timeout(timeout)).await
}

#[tauri::command]
pub async fn jarvis_post(path: String, body: serde_json::Value) -> Result<String, String> {
    if !WRITES.contains(&path.as_str()) {
        return Err("unknown action".into());
    }
    let timeout = if path == "/api/tool" { TOOL_TIMEOUT } else { POST_TIMEOUT };
    answer(HTTP.post(format!("{}{path}", base())).timeout(timeout).json(&body)).await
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

    #[test]
    fn only_the_known_questions_are_asked() {
        tauri::async_runtime::block_on(async {
            assert_eq!(jarvis_get("/api/tool".into()).await, Err("unknown question".into()));
            assert_eq!(jarvis_get("/api/graph/../chat".into()).await, Err("unknown question".into()));
            assert_eq!(jarvis_get("/api/pulso?desde=a&x=/chat".into()).await, Err("unknown question".into()));
            assert_eq!(jarvis_post("/api/chat".into(), serde_json::json!({})).await, Err("unknown action".into()));
            assert_eq!(jarvis_post("/api/feitos".into(), serde_json::json!({})).await, Err("unknown action".into()));
        });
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

// `missed_proto::Missed`, kept between runs — one small file per service, the
// twin of `MissedMessagesLedger` on the Mac. An account id and two moments in
// time: nothing anybody said.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{LazyLock, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::messages;
use crate::missed_proto::Missed;

static LEDGERS: LazyLock<Mutex<HashMap<&'static str, Missed>>> = LazyLock::new(|| {
    Mutex::new(
        [messages::ATO, messages::MATTERMOST, messages::WHATSAPP]
            .into_iter()
            .filter_map(|service| {
                let bytes = std::fs::read(path(service)).ok()?;
                Some((service, serde_json::from_slice(&bytes).ok()?))
            })
            .collect(),
    )
});

/// The moment to ask from, or None the first time this account connects.
pub fn connected(service: &'static str, account: &str) -> Option<i64> {
    if account.is_empty() {
        return None;
    }
    let mut ledgers = LEDGERS.lock().ok()?;
    let from = match ledgers.get_mut(service) {
        Some(known) if known.account == account => Some(known.connected(now())),
        _ => {
            ledgers.insert(service, Missed::new(account, now()));
            None
        }
    };
    save(service, ledgers.get(service));
    from
}

/// A message the service told us about, whoever it was for.
pub fn saw(service: &'static str, at: Option<i64>) {
    let (Some(at), Ok(mut ledgers)) = (at, LEDGERS.lock()) else { return };
    if ledgers.get_mut(service).is_some_and(|known| known.saw(at, now())) {
        save(service, ledgers.get(service));
    }
}

/// Everything missed is on the island.
pub fn settled(service: &'static str) {
    let Ok(mut ledgers) = LEDGERS.lock() else { return };
    if ledgers.get_mut(service).is_some_and(Missed::settled) {
        save(service, ledgers.get(service));
    }
}

/// A stored credential went away. Signed out is signed out: coming back in a
/// month starts from then.
pub fn forgot_secret(key: &str) {
    let service = match key {
        messages::ATO_PASSWORD_KEY => messages::ATO,
        messages::MATTERMOST_PASSWORD_KEY => messages::MATTERMOST,
        messages::WHATSAPP_LINKED_KEY => messages::WHATSAPP,
        _ => return,
    };
    if let Ok(mut ledgers) = LEDGERS.lock() {
        ledgers.remove(service);
        save(service, None);
    }
}

fn path(service: &str) -> PathBuf {
    crate::settings::local_dir().join(format!("missed-{service}.json"))
}

fn save(service: &str, ledger: Option<&Missed>) {
    let Some(json) = ledger.and_then(|known| serde_json::to_vec(known).ok()) else {
        let _ = std::fs::remove_file(path(service));
        return;
    };
    if crate::platform::ensure_private_dir(&crate::settings::local_dir()).is_ok() {
        let _ = std::fs::write(path(service), json);
    }
}

fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

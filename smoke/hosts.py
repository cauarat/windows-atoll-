"""Points a THROWAWAY copy of the app at the made-up Ato. Never run on the real tree."""
import sys
f = sys.argv[1] + "/windows/src-tauri/src/message_proto.rs"
s = open(f, encoding="utf-8").read()
for a, b in [
    ('ATO_USER_SERVICE: &str = "https://userservice-api.prd.o.actuar.cloud"', 'ATO_USER_SERVICE: &str = "http://127.0.0.1:8799/user"'),
    ('ATO_SUPPORT_SERVICE: &str = "https://supportservice-api.prd.o.actuar.cloud"', 'ATO_SUPPORT_SERVICE: &str = "http://127.0.0.1:8799/support"'),
    ('ATO_STORAGE_SERVICE: &str = "https://storageservice-api.prd.o.actuar.cloud"', 'ATO_STORAGE_SERVICE: &str = "http://127.0.0.1:8799/storage"'),
    ('ATO_SUPPORT_SERVICE.trim_start_matches("https://")', 'ATO_SUPPORT_SERVICE.trim_start_matches("http://")'),
    ('format!("wss://{host}/SupportHub', 'format!("ws://{host}/SupportHub'),
]:
    assert s.count(a) == 1, a
    s = s.replace(a, b)
open(f, "w", encoding="utf-8").write(s)
print("hosts changed")

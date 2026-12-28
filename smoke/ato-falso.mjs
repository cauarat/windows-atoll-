// A made-up Ato on this computer alone, for trying the real app with: it signs
// anyone in, keeps the hub open and has a customer write when asked to.
//   node ato-falso.mjs <pictures folder> <log file>
//   GET /push?scene=jpeg   the customer "Marina Costa - BV0000" sends that
import http from "node:http";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const [folder, logFile] = process.argv.slice(2);
const HOST = "http://127.0.0.1:8799";
const note = (t) => fs.appendFileSync(logFile, `${new Date().toISOString().slice(11, 23)} ${t}\n`);
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
const token = `${b64({ alg: "none" })}.${b64({ exp: Math.floor(Date.now() / 1000) + 7200 })}.x`;
const jpeg = "image/jpeg";
const SCENES = {
  jpeg: { file: "paisagem.jpg", type: jpeg, preview: "[anexo]" },
  legenda: { file: "retrato.jpg", type: jpeg, name: "", preview: "Olha o que aparece na catraca quando o aluno passa o dedo" },
  gif: { file: "festa.gif", type: "image/gif", preview: "[anexo]" },
  png: { file: "print.png", type: "image/png", name: "tela.png", preview: "[anexo] tela.png" },
  atrasado: { file: "paisagem.jpg", type: jpeg, preview: "[anexo]", late: 1 },
  falhou: { file: "paisagem.jpg", type: jpeg, preview: "[anexo]", broken: true },
  texto: { preview: "Bom dia! Consegue me ajudar com a catraca da recepção?" },
};
const PEOPLE = [
  { id: "eu0", username: "teste", first_name: "Atendente", last_name: "de Teste", nickname: "" },
  { id: "ana1", username: "ana.lima", first_name: "Ana Beatriz", last_name: "Lima", nickname: "" },
  { id: "rui2", username: "rui.alves", first_name: "Rui", last_name: "Alves", nickname: "" },
];
const sent = new Map();   // conversation → { scene, at, asked }
const hubs = new Set();
let count = 0;

function frame(text) {
  const body = Buffer.from(text);
  const head = body.length < 126 ? Buffer.from([0x81, body.length])
    : Buffer.from([0x81, 126, body.length >> 8, body.length & 255]);
  return Buffer.concat([head, body]);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, HOST), at = url.pathname;
  let got = "";
  req.on("data", (d) => (got += d));
  req.on("end", () => {
    const json = (o, code = 200) => { res.writeHead(code, { "content-type": "application/json" }); res.end(JSON.stringify(o)); };
    const q = decodeURIComponent(url.search);
    if (at === "/push") {
      const scene = SCENES[url.searchParams.get("scene")];
      const id = `conv-${++count}`, when = new Date().toISOString();
      sent.set(id, { scene, when, asked: 0 });
      const update = { conversationId: id, workspaceId: "w", contactId: "c", statusType: 1, assignedToAgentId: "eu", queueId: "q",
        lastMessageOnUtc: when, lastMessagePreview: scene.preview, lastMessageSenderType: 1 };
      for (const hub of hubs) hub.write(frame(JSON.stringify({ type: 1, target: "onConversationUpdated", arguments: [update] }) + "\x1e"));
      note(`sent ${url.searchParams.get("scene")} to ${hubs.size} app(s)`);
      return json({ id, apps: hubs.size });
    }
    note(`${req.method} ${at}${q.length < 200 ? q : q.slice(0, 200)}`);
    // As slow as a real sign-in: the island is on screen before the answer.
    if (at === "/user/Auth/Login" || at === "/user/Auth/Refresh") return setTimeout(() => json({ Token: token, TokenId: "t", TenantId: "t" }), 1800);
    if (at === "/user/UserProfile/GetByAuthPersonAsync") return json({ TenantId: "t" });
    if (at === "/support/Agents/me") return json([{ AgentId: "eu", WorkspaceId: "w", DisplayName: "Atendente de teste", QueueIds: ["q"] }]);
    if (at.endsWith("/OData/Queues")) return json({ value: [{ QueueId: "q", Name: "Sistema" }] });
    if (at.endsWith("/OData/Contacts")) return json({ value: [{ ContactId: "c", DisplayName: "Marina Costa - BV0000", PhoneE164: "5511900000000" }] });
    if (at.endsWith("/OData/Messages")) {
      const id = [...sent.keys()].reverse().find((k) => q.includes(`${k} `));
      const s = sent.get(id);
      if (!s) return json({ value: [] });
      s.asked++;
      const f = s.scene.file, ready = f && s.asked > (s.scene.late ?? 0);
      return json({ value: [{ MessageId: `m-${id}`, Body: "", AddedOnUtc: s.when, Attachments: ready ? [{
        MessageAttachmentId: `a-${id}`, FileName: s.scene.name ?? null, ContentType: s.scene.type,
        SizeBytes: fs.statSync(path.join(folder, f)).size, StorageFileId: id }] : [] }] });
    }
    // Mattermost, just as made up: an account, and people to write to.
    if (at === "/mm/api/v4/users/login") { res.setHeader("Token", "mmtoken"); return setTimeout(() => json(PEOPLE[0]), 1500); }
    if (at === "/mm/api/v4/users/me") return json(PEOPLE[0]);
    if (at === "/mm/api/v4/users/me/teams") return json([{ id: "team", name: "equipe" }]);
    if (at === "/mm/api/v4/users/me/channels") return json(PEOPLE.slice(1).map((p, i) => ({ id: `dm${i}`, name: [p.id, "eu0"].sort().join("__"), type: "D", last_post_at: 1000 - i })));
    if (at === "/mm/api/v4/users/ids") return json(PEOPLE.slice(1));
    if (at === "/mm/api/v4/users/search") { const term = JSON.parse(got).term.toLowerCase(); return json(PEOPLE.slice(1).filter((p) => `${p.first_name} ${p.last_name}`.toLowerCase().includes(term))); }
    if (at === "/mm/api/v4/channels/direct") return json({ id: "dm0", type: "D" }, 201);
    if (at === "/mm/api/v4/posts") { note(`written: ${got}`); return json({ id: "p1" }, 201); }
    if (at.startsWith("/support/OData/")) return json({ value: [] });
    if (at === "/storage/StorageObject/GetObject") return json({ Url: `${HOST}/arquivo/${url.searchParams.get("id")}` });
    if (at.startsWith("/arquivo/")) {
      const s = sent.get(at.slice(9))?.scene;
      if (!s || s.broken) return json({}, 500);
      res.writeHead(200, { "content-type": "application/octet-stream" });
      return res.end(fs.readFileSync(path.join(folder, s.file)));
    }
    if (/\/Conversations\/.*\/messages$/.test(at)) { note(`reply: ${got}`); return json({}); }
    note(`not answered: ${at}`);
    json({}, 404);
  });
});
server.on("upgrade", (req, socket) => {
  const key = crypto.createHash("sha1").update(req.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${key}\r\n\r\n`);
  let greeted = false;
  if (req.url.startsWith("/mm/")) {
    socket.once("data", () => { socket.write(frame('{"event":"hello","data":{},"seq":0}')); note("an app is on Mattermost"); });
    const beat = setInterval(() => socket.write(Buffer.from([0x89, 0])), 10000);
    const over = () => clearInterval(beat);
    socket.on("close", over); socket.on("error", over);
    return;
  }
  socket.on("data", () => { if (!greeted) { greeted = true; socket.write(frame("{}\x1e")); hubs.add(socket); note("an app is on the hub"); } });
  const ping = setInterval(() => socket.write(frame('{"type":6}\x1e')), 10000);
  const gone = () => { clearInterval(ping); hubs.delete(socket); };
  socket.on("close", gone); socket.on("error", gone);
});
server.listen(8799, "127.0.0.1", () => note("listening"));

import { DATABASES } from "./config.js";
import { call, createSample, healthAll, listAll, renew, signIn } from "./router.js";

const $ = (id) => document.getElementById(id);
const [DB01, DB02] = DATABASES;
let session = null; // chỉ giữ trong bộ nhớ, đóng trang là mất

function cell(row, text, className) {
  const td = row.insertCell();
  td.textContent = text;
  if (className) td.className = className;
}

function say(text, bad = false) {
  $("message").textContent = text;
  $("message").className = bad ? "bad" : "";
}

async function busy(work) {
  document.querySelectorAll("button").forEach((b) => (b.disabled = true));
  try {
    await work();
  } catch (error) {
    say(error.message, true);
  } finally {
    document.querySelectorAll("button").forEach((b) => (b.disabled = false));
  }
}

async function refreshView() {
  const states = await healthAll(DATABASES, session.access_token);
  const health = $("health");
  health.replaceChildren();
  for (const { db, health: h, error } of states) {
    const row = health.insertRow();
    cell(row, db.name);
    cell(row, h ? "Hoạt động" : error.message, h ? "good" : "bad");
    cell(row, h ? `${h.size_mb} / ${h.limit_mb} MB (${h.used_pct}%)` : "—");
    cell(row, h ? String(h.total) : "—");
  }
  const list = await listAll(DATABASES, session.access_token);
  $("rows").replaceChildren();
  for (const item of list.rows) {
    const row = $("rows").insertRow();
    cell(row, item.code);
    cell(row, item.db);
    cell(row, new Date(item.created_at).toLocaleString("vi-VN"));
  }
  $("total").textContent = `Tổng ${list.total} phiếu thử`;
  $("partial").hidden = list.missing.length === 0;
  $("partial").textContent = `Dữ liệu chưa đầy đủ: không đọc được ${list.missing.join(", ")}.`;
  return states;
}

const refused = (promise) =>
  promise.then(
    () => [false, "Không bị từ chối"],
    (e) => [[401, 403].includes(e.status), `Mã ${e.status}`],
  );

async function runChecks() {
  const bearer = session.access_token;
  const results = [];
  const check = async (name, work) => {
    let outcome;
    try {
      outcome = await work();
    } catch (error) {
      outcome = [false, error.message];
    }
    results.push([name, ...outcome]);
  };
  const [head, body, signature] = bearer.split(".");
  const forged = [head, body, (signature[0] === "A" ? "B" : "A") + signature.slice(1)].join(".");

  for (const db of DATABASES) {
    await check(`${db.name} nhận đăng nhập của DB01`, async () => {
      const h = await call(db, bearer, "d1_health");
      return [h.db === db.name, `PostgreSQL ${h.server_version}; ${h.extensions.join(", ")}`];
    });
    await check(`${db.name} từ chối khách`, () => refused(call(db, null, "d1_health")));
    await check(`${db.name} từ chối đăng nhập giả`, () => refused(call(db, forged, "d1_health")));
  }

  const made = [];
  await check("Phiếu mới chia đều hai Database", async () => {
    for (let i = 1; i <= 4; i++) made.push(await createSample(DATABASES, bearer, `Phiếu thử ${i}`));
    const count = (name) => made.filter((m) => m.db === name).length;
    return [count("DB01") > 0 && count("DB02") > 0, `DB01: ${count("DB01")}, DB02: ${count("DB02")}`];
  });
  await check("Mã phiếu không trùng, đúng dải số", async () => {
    const right = made.every((m) => Number(m.code.slice(-6)) > 500000 === (m.db === "DB02"));
    return [made.length === 4 && right && new Set(made.map((m) => m.code)).size === 4, made.map((m) => m.code).join(", ")];
  });
  for (const db of DATABASES) {
    await check(`${db.name}: gửi lại không tạo phiếu trùng`, async () => {
      const args = { p_request: crypto.randomUUID(), p_note: "Phiếu gửi hai lần" };
      const first = await call(db, bearer, "d1_create", args);
      const second = await call(db, bearer, "d1_create", args);
      return [first.code === second.code && second.repeated, second.code];
    });
  }
  await check("Danh sách gộp đủ hai Database", async () => {
    const list = await listAll(DATABASES, bearer, 100);
    const codes = new Set(list.rows.map((r) => r.code));
    return [list.missing.length === 0 && made.length === 4 && made.every((m) => codes.has(m.code)), `${list.total} phiếu`];
  });

  $("checks").replaceChildren();
  for (const [name, ok, detail] of results) {
    const row = $("checks").insertRow();
    cell(row, name);
    cell(row, ok ? "Đạt" : "Không đạt", ok ? "good" : "bad");
    cell(row, detail);
  }
  const passed = results.filter((r) => r[1]).length;
  say(`Kiểm tra xong: ${passed}/${results.length} mục đạt.`, passed < results.length);
  await refreshView();
}

$("login").addEventListener("submit", (event) => {
  event.preventDefault();
  busy(async () => {
    session = await signIn(DB01, $("email").value, $("password").value);
    $("password").value = "";
    $("login").hidden = true;
    $("main").hidden = false;
    for (const db of DATABASES) {
      $(`setup-${db.name}`).textContent = `select d1.setup('${db.name}', '${DB01.url}', '${session.user.id}');`;
    }
    say("Đã đăng nhập.");
    const states = await refreshView();
    $("setup").open = states.some((s) => !s.health);
  });
});
$("run").addEventListener("click", () => busy(runChecks));
$("reload").addEventListener("click", () => busy(refreshView));
$("renew").addEventListener("click", () =>
  busy(async () => {
    session = await renew(DB01, session.refresh_token);
    say("Gia hạn đăng nhập được.");
  }),
);

if (![DB01, DB02].every((db) => db.url && db.key)) {
  $("login").hidden = true;
  say("Chưa khai báo hai Database. Trang sẽ dùng được sau khi có địa chỉ và khóa công khai.");
}

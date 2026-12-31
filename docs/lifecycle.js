// Vòng đời dữ liệu: sao lưu, phục hồi, gói lưu trữ, gộp gói, nạp lại. Đọc ghi qua hàm của Database; tệp được tạo và mở ngay tại máy người dùng, không lưu ở máy chủ nào.
import { DATABASES } from "./config.js";
import { ApiError, call as online, nudge } from "./router.js";
import { PackError, PackWriter, readPack, shaText } from "./pack.js";

const [DB01, DB02] = DATABASES;
const nameOf = (code) => DATABASES[code === "DB02" ? 1 : 0];
const refusal = (text) => new ApiError(text, { status: 400, code: "REFUSED" });

let send = online;
export const sendBy = (way) => { send = way ?? online; }; // trang kiểm tra dùng để gọi bằng tài khoản thử

// Mất mạng giữa chừng thì gọi lại. Mọi lời gọi ở đây làm lại không sinh thêm gì.
async function call(db, name, p, turns = 4) {
  for (let turn = 1; ; turn++) {
    try { return await send(db, name, p === undefined ? {} : { p }); } catch (error) {
      if ((error.status !== 0 && !(error.status >= 500)) || turn === turns) throw error;
      await new Promise((r) => setTimeout(r, 1000 * turn));
    }
  }
}
// Làm nhiều việc cùng lúc, tối đa `wide` việc một lượt. Hỏng một việc thì dừng cả.
async function many(list, wide, work) {
  let next = 0, stop = false;
  const results = await Promise.allSettled(Array.from({ length: wide }, async () => { while (!stop && next < list.length) { try { await work(list[next++]); } catch (e) { stop = true; throw e; } } }));
  const failed = results.find((r) => r.status === "rejected");
  if (failed) throw failed.reason;
}
const groups = (list, size) => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, (i + 1) * size));
const plus = (counts, raw) => { for (const [t, rows] of Object.entries(raw)) counts[t] = (counts[t] ?? 0) + rows.length; };

// Đọc các phiếu của một lần tạo gói. onBundle nhận từng phiếu trọn vẹn; trả về các phiếu không còn lấy được.
async function readRecords(db, kind, begin, onBundle, tell, state) {
  const skipped = new Set();
  let core = begin.core_no;
  await many(groups(begin.records.map((r) => r[0]), kind === "BACKUP" ? 20 : 8), 3, async (uids) => {
    const answer = await call(db, "qaf_pack_rows", { kind, ticket: begin.ticket, uids });
    if (answer.bundles.length + answer.skipped.length !== uids.length) throw refusal(`${db.name} trả về thiếu phiếu. Không tạo tệp.`);
    core = Math.max(core ?? 0, answer.core_no ?? 0);
    for (const uid of answer.skipped) skipped.add(uid);
    for (const b of answer.bundles) {
      if ((await shaText(b.raw)) !== b.sha) throw refusal("Nội dung phiếu bị sai lệch khi truyền. Hãy làm lại.");
      await onBundle(b);
    }
    state.done += uids.length;
    if (tell(state.done, state.all) === false) throw refusal("Đã dừng theo yêu cầu.");
  });
  return { skipped, core };
}

// ------------------------------------------------------------------ sao lưu
// base: bản toàn bộ làm gốc {pack_id, starts}, khi chỉ lấy phần thay đổi. DB02 đọc trước, DB01 đọc sau: danh mục ở DB01 không bao giờ cũ hơn DB02.
export async function makeBackup({ key, environment, base = null, tell = () => {} }) {
  const start = Date.now(), packId = crypto.randomUUID(), w = await PackWriter.start({ kind: "BACKUP", key, packId, environment });
  const begins = {}, counts = {}, starts = {}, state = { done: 0, all: 0 };
  await w.line({ t: "manifest", pack_id: packId, kind: "BACKUP", environment, base: base?.pack_id ?? null, order: ["DB02", "DB01"] });
  for (const db of [DB02, DB01]) {
    const since = base?.starts[db.name] ?? null;
    if (base && !since) throw refusal("Bản toàn bộ làm gốc không đủ hai Database. Hãy sao lưu toàn bộ.");
    const b = await call(db, "qaf_pack_begin", { kind: "BACKUP", pack_id: packId, since }, 1), n = {};
    if (b.db !== db.name || b.environment !== environment) throw refusal(`${db.name} trả lời không đúng vai trò. Không tạo tệp; hãy báo quản trị.`);
    begins[db.name] = b; starts[db.name] = b.at; state.all += b.records.length;
    const { skipped } = await readRecords(db, "BACKUP", b, async (x) => { plus(n, JSON.parse(x.raw)); await w.line({ t: "record", db: db.name, uid: x.uid, code: x.code, raw: x.raw, sha: x.sha }); }, tell, state);
    for (const tab of ["audit_log", "security_log"]) {
      for (let after = 0; ;) {
        const part = await call(db, "qaf_pack_rest", { ticket: b.ticket, part: tab, after, since });
        if (!part.n) break;
        await w.line({ t: "log", db: db.name, tab, raw: part.raw, sha: part.sha, n: part.n });
        n[tab] = (n[tab] ?? 0) + part.n; after = part.last;
      }
    }
    const small = await call(db, "qaf_pack_rest", { ticket: b.ticket, part: "small" });
    await w.line({ t: "small", db: db.name, tabs: small.tabs, sha: small.sha });
    if (db === DB01) await w.line({ t: "core", db: db.name, ...(await call(db, "qaf_pack_rest", { ticket: b.ticket, part: "core" })) });
    await w.line({ t: "database", db: db.name, schema: b.schema, instance: b.instance, stage: b.stage, core_no: b.core_no, at: b.at, since, all: b.all.filter((u) => !skipped.has(u)), logs: b.logs });
    counts[db.name] = n;
  }
  await w.line({ t: "end", counts });
  const made = await w.save();
  const done = { kind: "BACKUP", key_id: made.head.key_id, base: base?.pack_id ?? null, starts, scope: [["Phạm vi", base ? "Phần thay đổi" : "Toàn bộ"]], counts, bytes: made.bytes, sha256: made.sha256, seconds: Math.round((Date.now() - start) / 100) / 10 };
  for (const db of [DB02, DB01]) await call(db, "qaf_pack_done", { ...done, ticket: begins[db.name].ticket });
  return { ...made, packId, counts, starts, name: fileName("BACKUP", environment, base ? "phan_thay_doi" : "toan_bo", packId) };
}
export function fileName(kind, environment, what, packId) {
  const t = new Date(Date.now() + 7 * 3600000).toISOString().replace(/\D/g, "");
  return `QA-FORM_${environment}_${kind === "BACKUP" ? "sao_luu" : "luu_tru"}_${what}_${t.slice(0, 8)}_${t.slice(8, 14)}_${packId.slice(0, 8)}.${kind === "BACKUP" ? "qafb" : "qafa"}`;
}

// ------------------------------------------------------------------ gói lưu trữ
export async function previewArchive(filter) {
  const sides = await Promise.all(DATABASES.map((db) => call(db, "qaf_pack_begin", { ...filter, kind: "ARCHIVE", preview: true })));
  if (sides[0].use !== sides[1].use || sides[0].environment !== sides[1].environment) throw refusal("Hai Database không cùng môi trường hoặc giai đoạn. Không tạo gói; hãy báo quản trị.");
  return { sides, words: sides[0].words, records: sides.reduce((n, s) => n + s.records.length, 0), revisions: sides.reduce((n, s) => n + s.records.reduce((m, r) => m + r[2], 0), 0), left: sides.flatMap((s, i) => s.left.map((x) => [...x, DATABASES[i].name])), size: sides.reduce((n, s) => n + Number(s.chars), 0) * PACKED };
}
const PACKED = 0.36; // cỡ gói so với số chữ của dữ liệu gốc, đo trên dữ liệu giả; chỉ để ước lượng

export async function makeArchive({ filter, key, environment, by, tell = () => {} }) {
  const start = Date.now(), packId = crypto.randomUUID();
  const begins = await Promise.all(DATABASES.map((db) => call(db, "qaf_pack_begin", { ...filter, kind: "ARCHIVE", pack_id: packId }, 1)));
  if (!begins.some((b) => b.records.length)) throw refusal("Không có phiếu nào đủ điều kiện trong phạm vi đã chọn.");
  if (begins.some((b) => b.use !== begins[0].use || b.environment !== environment)) throw refusal("Hai Database không cùng môi trường hoặc giai đoạn. Không tạo gói; hãy báo quản trị.");
  const w = await PackWriter.start({ kind: "ARCHIVE", key, packId, environment }), counts = {}, state = { done: 0, all: begins.reduce((n, b) => n + b.records.length, 0) }, roots = {};
  await w.line({ t: "manifest", pack_id: packId, kind: "ARCHIVE", environment, use: begins[0].use, by, made_at: w.head.made_at, scope: begins[0].words, sources: begins.map((b) => ({ db: b.db, instance: b.instance, stage: b.stage, schema: b.schema, core_no: b.core_no, at: b.at, records: b.records.length })), merged: [] });
  await Promise.all(begins.map((b, i) => readRecords(DATABASES[i], "ARCHIVE", b, async (x) => {
    plus(counts, JSON.parse(x.raw));
    for (const [k, ids] of Object.entries(x.refs)) for (const id of ids) (roots[k] ??= new Set()).add(id);
    await w.line({ t: "record", db: b.db, source: b.instance, uid: x.uid, code: x.code, raw: x.raw, sha: x.sha, marks: x.marks, revs: x.revs });
    counts.records = (counts.records ?? 0) + 1;
  }, tell, state).then(({ skipped }) => { if (skipped.size) throw refusal("Có phiếu vừa thay đổi trạng thái trong lúc tạo gói. Hãy tạo lại."); })));
  // Danh mục, biểu mẫu, tiêu chuẩn mà các phiếu dùng tới: lấy ở DB01, nơi giữ bản chính.
  const refs = await call(DB01, "qaf_pack_refs", { kind: "ARCHIVE", ticket: begins[0].ticket, refs: Object.fromEntries(Object.entries(roots).map(([k, v]) => [k, [...v]])) });
  for (const [tab, rows] of Object.entries(refs)) { await w.line({ t: "ref", tab, rows }); counts[tab] = rows.length; }
  await w.line({ t: "end", counts });
  const made = await w.save(), done = { kind: "ARCHIVE", key_id: made.head.key_id, starts: {}, scope: begins[0].words, counts, bytes: made.bytes, sha256: made.sha256, seconds: Math.round((Date.now() - start) / 100) / 10 };
  for (const [i, b] of begins.entries()) await call(DATABASES[i], "qaf_pack_done", { ...done, ticket: b.ticket });
  return { ...made, packId, counts, name: fileName("ARCHIVE", environment, "ho_so", packId) };
}

// ------------------------------------------------------------------ gộp gói
const same = (a, b) => Object.keys(a).every((k) => !(k in b) || a[k] === b[k]);
const covers = (a, b) => Object.keys(b).every((k) => k in a); // a có đủ mọi Revision của b
// Gộp nhiều gói lưu trữ thành một gói mới; gói nguồn giữ nguyên. Khóa ghép: UUID và Revision. Trùng và giống nhau: giữ một. Trùng mà khác nội dung: dừng, báo ra, không có gói.
export async function mergeArchives({ files, keys, key, by, ticket = null, packId = crypto.randomUUID(), tell = () => {} }) {
  if (files.length < 2) throw new PackError("Hãy chọn từ hai gói lưu trữ trở lên.");
  const packs = [], best = new Map(), refs = new Map(), conflicts = [];
  let twice = 0;
  for (const [i, file] of files.entries()) {
    const pack = { file, manifest: null };
    packs.push(pack);
    await readPack(file, keys, async (x, head) => {
      if (head.kind !== "ARCHIVE") throw new PackError(`“${file.name}” là bản sao lưu, không phải gói lưu trữ.`);
      if (x.t === "manifest") pack.manifest = x;
      else if (x.t === "record") {
        const old = best.get(x.uid);
        if (!old) return void best.set(x.uid, { i, marks: x.marks, code: x.code, sha: x.sha });
        twice += 1;
        if (!same(old.marks, x.marks) || !covers(old.marks, x.marks) && !covers(x.marks, old.marks)) conflicts.push([x.code, packs[old.i].file.name, file.name]);
        else if (!covers(old.marks, x.marks) || covers(x.marks, old.marks) && pack.manifest.made_at > packs[old.i].manifest.made_at) best.set(x.uid, { i, marks: x.marks, code: x.code, sha: x.sha }); // giữ bản có đủ Revision hơn, bằng nhau thì bản lập sau
      } else if (x.t === "ref") for (const [k, row] of x.rows) {
        const id = `${x.tab}|${k}`, old = refs.get(id);
        if (!old || packs[old.i].manifest.made_at < pack.manifest.made_at) refs.set(id, { i, tab: x.tab, k, row });
      }
    }, (a, b) => tell(i + a / b, files.length * 2));
    const [m, first] = [pack.manifest, packs[0].manifest];
    if (m.environment !== first.environment || m.use !== first.use) throw new PackError("Các gói thuộc môi trường hoặc loại hồ sơ khác nhau (FAKE, UAT, chính thức không được trộn). Không tạo gói gộp.");
    if (packs.slice(0, -1).some((p) => p.manifest.pack_id === m.pack_id)) throw new PackError("Có gói được chọn hai lần.");
  }
  if (conflicts.length) return { conflicts, twice };
  const first = packs[0].manifest, w = await PackWriter.start({ kind: "ARCHIVE", key, packId, environment: first.environment }), counts = {}, sources = new Map();
  const scope = [["Gộp từ", packs.map((p) => p.manifest.pack_id.slice(0, 8)).join(", ")], ...packs.map((p) => [`Gói ${p.manifest.pack_id.slice(0, 8)}`, p.manifest.scope.map(([a, b]) => `${a}: ${b}`).join("; ")])];
  for (const s of packs.flatMap((p) => p.manifest.sources)) sources.set(s.instance, s);
  await w.line({ t: "manifest", pack_id: packId, kind: "ARCHIVE", environment: first.environment, use: first.use, by, made_at: w.head.made_at, scope, sources: [...sources.values()], merged: packs.map((p) => ({ pack_id: p.manifest.pack_id, name: p.file.name, made_at: p.manifest.made_at, bytes: p.file.size })) });
  for (const [i, file] of files.entries()) await readPack(file, keys, async (x) => {
    if (x.t !== "record" || best.get(x.uid)?.i !== i) return;
    best.get(x.uid).i = -1; plus(counts, JSON.parse(x.raw)); counts.records = (counts.records ?? 0) + 1;
    await w.line(x);
  }, (a, b) => tell(files.length + i + a / b, files.length * 2));
  const tabs = Object.groupBy ? Object.groupBy(refs.values(), (r) => r.tab) : [...refs.values()].reduce((o, r) => { (o[r.tab] ??= []).push(r); return o; }, {});
  for (const [tab, rows] of Object.entries(tabs)) { await w.line({ t: "ref", tab, rows: rows.map((r) => [r.k, r.row]) }); counts[tab] = rows.length; }
  await w.line({ t: "end", counts });
  const made = await w.save();
  if (ticket) for (const [db, t] of ticket) await call(db, "qaf_pack_done", { kind: "ARCHIVE", ticket: t, key_id: made.head.key_id, starts: {}, scope, counts, bytes: made.bytes, sha256: made.sha256 });
  return { ...made, conflicts, twice, counts, packId, name: fileName("ARCHIVE", first.environment, "gop", packId) };
}
export async function mergeTicket(packId, ids) {
  return Promise.all(DATABASES.map(async (db) => [db, (await call(db, "qaf_pack_begin", { kind: "ARCHIVE", pack_id: packId, merge: ids }, 1)).ticket]));
}

// ------------------------------------------------------------------ nạp lại hồ sơ từ gói lưu trữ
// check = true: chỉ xem trước. Trả về {NEW, SAME, ...: [[mã phiếu, Database]]}.
export async function importArchive({ file, keys, check, tell = () => {} }) {
  const out = {}, hold = { DB01: [], DB02: [] };
  let manifest = null;
  const push = async (db) => {
    const list = hold[db.name]; hold[db.name] = [];
    for (const source of new Set(list.map((x) => x.source))) {
      const own = list.filter((x) => x.source === source);
      const answer = await call(db, "qaf_import", { environment: manifest.environment, source, pack_id: manifest.pack_id, check, bundles: own.map(({ uid, raw }) => ({ uid, raw })) });
      for (const [, code, state] of answer) (out[state] ??= []).push([code, db.name]);
    }
  };
  await readPack(file, keys, async (x, head) => {
    if (head.kind !== "ARCHIVE") throw new PackError("Đây là bản sao lưu. Bản sao lưu chỉ dùng ở phần Phục hồi.");
    if (x.t === "manifest") manifest = x;
    if (x.t !== "record") return;
    const list = hold[x.db]; list.push(x);
    if (list.length === 20 || list.reduce((n, y) => n + y.raw.length, 0) > 2e6) await push(nameOf(x.db));
  }, tell);
  for (const db of DATABASES) if (hold[db.name].length) await push(db);
  return { manifest, out };
}

// ------------------------------------------------------------------ phục hồi cả Database
// files: bản toàn bộ, và nếu có thì một bản phần thay đổi lập từ chính bản đó. Trả về nội dung đã ghép, mỗi Database một phần.
export async function openBackup(files, keys, tell = () => {}) {
  const packs = [];
  for (const [i, file] of files.entries()) {
    const p = { file, manifest: null, sides: {} }, side = (db) => (p.sides[db] ??= { records: new Map(), logs: [] });
    await readPack(file, keys, async (x, head) => {
      if (head.kind !== "BACKUP") throw new PackError(`“${file.name}” là gói lưu trữ, không phải bản sao lưu.`);
      if (x.t === "manifest") p.manifest = x;
      else if (x.t === "record") side(x.db).records.set(x.uid, { sha: x.sha, code: x.code, blob: new Blob([x.raw]) });
      else if (x.t === "log") side(x.db).logs.push({ tab: x.tab, sha: x.sha, blob: new Blob([x.raw]) });
      else if (x.t === "small") side(x.db).small = x;
      else if (x.t === "core") side(x.db).core = x;
      else if (x.t === "database") side(x.db).info = x;
    }, (a, b) => tell(i + a / b, files.length));
    packs.push(p);
  }
  const full = packs.find((p) => !p.manifest.base), more = packs.filter((p) => p.manifest.base);
  if (!full || more.length > 1 || packs.length !== 1 + more.length) throw new PackError("Hãy chọn một bản sao lưu toàn bộ, kèm nhiều nhất một bản phần thay đổi mới nhất.");
  if (more[0] && more[0].manifest.base !== full.manifest.pack_id) throw new PackError("Bản phần thay đổi này không lập từ bản toàn bộ đã chọn. Hãy chọn đúng cặp.");
  const last = more[0] ?? full, sides = {};
  for (const db of ["DB01", "DB02"]) {
    const a = full.sides[db], b = last.sides[db];
    if (!a?.info || !b?.info || !b.small || db === "DB01" && !b.core) throw new PackError("Bản sao lưu thiếu nội dung. Không phục hồi.");
    const records = b.info.all.map((uid) => { const r = b.records.get(uid) ?? a.records.get(uid); if (!r) throw new PackError(`Bản sao lưu thiếu một phiếu của ${db}. Không phục hồi.`); return { uid, ...r }; });
    sides[db] = { info: b.info, small: b.small, core: b.core, records, logs: a === b ? a.logs : [...a.logs, ...b.logs] };
  }
  return { packId: last.manifest.pack_id, environment: full.manifest.environment, at: last.sides.DB02.info.at, sides };
}
const loadHead = (b, db) => { const i = b.sides[db].info; return { db, environment: b.environment, schema: i.schema, source: i.instance, core_no: i.core_no }; };
export const checkRestore = (b, db) => call(nameOf(db), "qaf_load", { step: "check", pack_id: b.packId, ...loadHead(b, db) }).catch((error) => {
  // DB02 mới dựng chưa biết ai có quyền gì cho tới khi nhận danh mục từ DB01.
  if (db === "DB02" && error.code === "NOT_ALLOWED") return { problems: ["DB02 chưa có đủ danh mục và quyền. Hãy phục hồi DB01 rồi ghép đôi hai Database trước."] };
  throw error;
});
export async function restore(b, db, tell = () => {}) {
  const s = b.sides[db], to = nameOf(db), step = (name, p = {}) => call(to, "qaf_load", { ...p, step: name, pack_id: b.packId }), counts = {}, ids = { audit_log: new Set(), security_log: new Set() }, last = {};
  // Đếm trước khi ghi: số dòng phải có sau khi phục hồi.
  for (const r of s.records) plus(counts, JSON.parse(await r.blob.text()));
  for (const l of s.logs) for (const x of JSON.parse(await l.blob.text())) ids[l.tab].add(x.id);
  for (const [t, set] of Object.entries(ids)) { counts[t] = set.size; last[t] = [...set].reduce((a, n) => Math.max(a, n), 0); if (set.size < s.info.logs[t][0]) throw new PackError("Bản sao lưu thiếu nhật ký. Không phục hồi."); }
  for (const t of ["iqc_record", "iqc_sample_result", "record_confirmation", "record_status_history"]) counts[t] ??= 0;
  const all = s.records.length + s.logs.length + 3;
  let done = 0;
  const go = (n) => { done += n; tell(done, all); };
  await step("open", { ...loadHead(b, db), last }); go(1);
  if (db === "DB01") await step("core", { tabs: s.core.tabs, digest: s.core.digest, no: s.core.no });
  for (const list of groups(s.records, 20)) { await step("records", { bundles: await Promise.all(list.map(async (r) => ({ uid: r.uid, sha: r.sha, raw: await r.blob.text() }))) }); go(list.length); }
  for (const l of s.logs) { await step("logs", { tab: l.tab, sha: l.sha, raw: await l.blob.text() }); go(1); }
  await step("small", { tabs: s.small.tabs, sha: s.small.sha }); go(1);
  await step("close", { counts, last }); go(1);
  return counts;
}
export { nudge };

// Thay cho router.js trong trình đọc ngoại tuyến: trả lời đúng các câu hỏi mà trang phiếu, lịch sử, tệp xuất và dữ liệu tổng hợp vẫn hỏi Database, lấy từ gói đang mở. Không có mạng, không ghi gì.
import { DATABASES } from "./config.js";
export const [DB01, DB02] = DATABASES;
export class ApiError extends Error {
  constructor(message, { status = 0, code = "", details = null } = {}) { super(message); this.status = status; this.code = code; this.details = details; }
}
let pack = null; // {records: Map(id → {entry, blob}), chosen: [id]}
export const usePack = (p) => (pack = p);
export const dbOf = (id) => (Number(id) >= 1e12 ? DB02 : DB01);
export const other = (db) => (db === DB01 ? DB02 : DB01);
export const split = (ids) => DATABASES.map((db) => [db, ids.filter((id) => dbOf(id) === db)]).filter(([, own]) => own.length);
export const currentToken = async () => "";
export const nudge = async () => true;
const whole = async (id) => {
  const r = pack?.records.get(Number(id));
  if (!r) throw new ApiError("Không có phiếu này trong gói đang mở.", { status: 404, code: "NOT_FOUND" });
  return JSON.parse(await r.blob.text());
};
const sum = (rows) => Object.values(rows).reduce((a, b) => a + b, 0);
export async function call(db, name, args) {
  if (name === "qaf_record") return (await whole(args.p_id)).page;
  if (name === "qaf_record_history") return (await whole(args.p_id)).history;
  if (name === "qaf_record_export") return { ...(await whole(args.p_id)).file, format: args.p_format, at: new Date().toISOString() };
  if (name === "qaf_dataset_begin") {
    const own = pack.chosen.map((id) => pack.records.get(id).entry).filter((e) => dbOf(e.id) === db), rows = {};
    for (const e of own) for (const [k, n] of Object.entries(e.n)) rows[k] = (rows[k] ?? 0) + n;
    return { ticket: 1, environment: pack.manifest.environment, use: pack.manifest.use, core_no: 0, records: own.length, total: sum(rows), rows, list: own.map((e) => [e.id, e.row.received, e.row.code, e.rev, null, sum(e.n), "1"]) };
  }
  if (name === "qaf_dataset_rows") return { core_no: 0, records: await Promise.all(args.p_ids.map(async (id) => ({ ...(await whole(id)).data, mark: "1" }))) };
  if (name === "qaf_dataset_end") return true;
  throw new ApiError("Trình đọc ngoại tuyến chỉ xem, không thực hiện được việc này.", { status: 400, code: "REFUSED" });
}

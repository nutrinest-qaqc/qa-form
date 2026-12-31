// Gói mã hóa của QA-FORM: bản sao lưu (.qafb) và gói lưu trữ (.qafa). Dùng chung cho trang Web và trình đọc ngoại tuyến, không gọi máy chủ.
// Bố cục tệp: "QAFPACK1" | độ dài phần đầu (4 byte) | phần đầu JSON (chỉ thông tin kỹ thuật) | từng khối: độ dài (4 byte) + khối mã hóa.
// Nội dung là các dòng JSON, nén gzip rồi mã hóa AES-256-GCM theo khối 1 MiB. Khóa AES sinh riêng cho từng gói, bọc bằng khóa công khai RSA-OAEP.
// Mỗi khối gắn với phần đầu, số thứ tự và dấu “khối cuối”: sửa, cắt bớt, đổi chỗ hay ghép hai gói đều bị phát hiện khi mở.
export const FORMAT = 1;
export const EXT = { BACKUP: "qafb", ARCHIVE: "qafa" };
const MAGIC = "QAFPACK1", CHUNK = 1 << 20, HEAD_MAX = 65536, LINE_MAX = 200e6;
export const LIMITS = { total: 8e9 }; // tổng số byte sau khi giải nén; gói vượt mức này bị từ chối
const enc = new TextEncoder(), RSA = { name: "RSA-OAEP", hash: "SHA-256" };

export class PackError extends Error {}
const bad = (text) => new PackError(text);
const able = () => { if (typeof DecompressionStream === "undefined" || !globalThis.crypto?.subtle) throw bad("Trình duyệt này không mở được gói. Hãy dùng Chrome hoặc Edge bản mới, và mở tệp trực tiếp từ ổ đĩa."); };
const DAMAGED = "Gói bị hỏng, bị cắt bớt hoặc đã bị sửa. Không dùng nội dung của gói này.";

const hex = (buffer) => [...new Uint8Array(buffer)].map((b) => b.toString(16).padStart(2, "0")).join("");
const sha = (data) => crypto.subtle.digest("SHA-256", data);
export const shaText = async (text) => hex(await sha(enc.encode(text)));
export const shaFile = async (blob) => hex(await sha(await blob.arrayBuffer()));
const b64 = (buffer) => { let s = ""; for (const b of new Uint8Array(buffer)) s += String.fromCharCode(b); return btoa(s); };
const un64 = (text) => Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
const u32 = (n) => new Uint8Array([n >>> 24, n >>> 16, n >>> 8, n]);
const iv = (n) => new Uint8Array([0, 0, 0, 0, 0, 0, 0, 0, ...u32(n)]);
const seal = (head, n, last) => { const a = new Uint8Array(37); a.set(head); a.set(u32(n), 32); a[36] = last ? 1 : 0; return a; };

// ------------------------------------------------------------------ khóa
const keyId = async (n) => (await shaText(n)).slice(0, 16);
const importPublic = (k) => crypto.subtle.importKey("jwk", { kty: "RSA", n: k.n, e: k.e }, RSA, false, ["encrypt"]);

// Tạo một cặp khóa. Phần mở gói chỉ nằm trong tệp khóa trả về; chỉ phần “public” được gửi đi.
export async function newKey(use, environment) {
  able();
  const pair = await crypto.subtle.generateKey({ ...RSA, modulusLength: 3072, publicExponent: new Uint8Array([1, 0, 1]) }, true, ["encrypt", "decrypt"]);
  const jwk = await crypto.subtle.exportKey("jwk", pair.privateKey), id = await keyId(jwk.n), { kty, n, e, d, p, q, dp, dq, qi } = jwk;
  const text = JSON.stringify({ format: "QAFKEY1", note: "Tệp khóa mở gói của QA-FORM. Ai có tệp này và tệp gói thì đọc được toàn bộ dữ liệu. Không gửi kèm gói, không đưa lên mạng.", use, environment, key_id: id, made_at: new Date().toISOString(), private: { kty, n, e, d, p, q, dp, dq, qi } }, null, 1);
  return { id, use, public: { kty, n, e }, file: new Blob([text], { type: "application/json" }) };
}
export async function readKey(file) {
  able();
  const wrong = "Tệp này không phải tệp khóa của QA-FORM (đuôi .qafkey).";
  if (!file || file.size > 20000) throw bad(file ? wrong : "Hãy chọn tệp khóa.");
  let k;
  try { k = JSON.parse(await file.text()); } catch { throw bad(wrong); }
  if (k?.format !== "QAFKEY1" || !k.private?.n || (await keyId(k.private.n)) !== k.key_id) throw bad(wrong);
  try {
    return { id: k.key_id, use: k.use, environment: k.environment, public: { kty: "RSA", n: k.private.n, e: k.private.e }, open: await crypto.subtle.importKey("jwk", k.private, RSA, false, ["decrypt"]) };
  } catch { throw bad("Tệp khóa bị hỏng."); }
}

// ------------------------------------------------------------------ ghi gói
export class PackWriter {
  static async start({ kind, key, packId = crypto.randomUUID(), environment }) {
    const w = new PackWriter(), data = crypto.getRandomValues(new Uint8Array(32));
    w.key = await crypto.subtle.importKey("raw", data, "AES-GCM", false, ["encrypt"]);
    w.head = { format: FORMAT, kind, pack_id: packId, environment, made_at: new Date().toISOString(), app: "QA-FORM ONLINE", reader: FORMAT, cipher: "AES-256-GCM", key_wrap: "RSA-OAEP-3072-SHA256", key_id: await keyId(key.n), key: b64(await crypto.subtle.encrypt(RSA, await importPublic(key), data)) };
    data.fill(0);
    const bytes = enc.encode(JSON.stringify(w.head));
    w.mark = new Uint8Array(await sha(bytes));
    w.parts = [enc.encode(MAGIC), u32(bytes.length), bytes];
    w.n = 0;
    const gzip = new CompressionStream("gzip");
    w.input = gzip.writable.getWriter();
    w.done = w.#encrypt(gzip.readable.getReader());
    w.done.catch(() => {}); // lỗi được báo ở save()
    return w;
  }
  async #encrypt(reader) {
    let hold = [], size = 0;
    const put = async (last) => {
      const chunk = new Blob(hold), take = last ? chunk.size : CHUNK, plain = await chunk.slice(0, take).arrayBuffer();
      const box = await crypto.subtle.encrypt({ name: "AES-GCM", iv: iv(this.n), additionalData: seal(this.mark, this.n, last) }, this.key, plain);
      this.parts.push(new Blob([u32(box.byteLength), box]));
      this.n += 1;
      hold = take < chunk.size ? [chunk.slice(take)] : [];
      size = chunk.size - take;
    };
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      hold.push(value); size += value.length;
      while (size > CHUNK) await put(false);
    }
    await put(true);
  }
  // Mỗi dòng là một đối tượng JSON.
  async line(value) {
    await this.input.ready;
    await this.input.write(enc.encode(`${JSON.stringify(value)}\n`));
  }
  async save() {
    await this.input.close();
    await this.done;
    const blob = new Blob(this.parts, { type: "application/octet-stream" });
    return { blob, sha256: await shaFile(blob), bytes: blob.size, head: this.head };
  }
}

// ------------------------------------------------------------------ đọc gói
export async function readHead(file) {
  const start = new Uint8Array(await file.slice(0, 12).arrayBuffer());
  if (start.length < 12 || new TextDecoder().decode(start.slice(0, 8)) !== MAGIC) throw bad("Tệp này không phải gói của QA-FORM (đuôi .qafa hoặc .qafb).");
  const size = new DataView(start.buffer).getUint32(8);
  if (size < 2 || size > HEAD_MAX || file.size < 12 + size) throw bad(DAMAGED);
  const bytes = new Uint8Array(await file.slice(12, 12 + size).arrayBuffer());
  let head;
  try { head = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes)); } catch { throw bad(DAMAGED); }
  if (head.format > FORMAT || head.reader > FORMAT) throw bad(`Gói được lập bằng phiên bản mới hơn (định dạng ${head.format}). Hãy dùng trình đọc mới hơn.`);
  if (head.format !== FORMAT || !EXT[head.kind] || head.cipher !== "AES-256-GCM" || typeof head.key !== "string") throw bad(DAMAGED);
  return { head, at: 12 + size, mark: new Uint8Array(await sha(bytes)) };
}

// Đọc hết gói, gọi onLine cho từng dòng. Chỉ khi trả về bình thường thì gói mới nguyên vẹn; đang đọc mà lỗi thì bỏ hết phần đã nhận.
export async function readPack(file, keys, onLine, tell = () => {}) {
  able();
  const { head, at, mark } = await readHead(file), key = keys.find((k) => k.id === head.key_id);
  if (!key) throw bad(`Khóa không đúng với gói này: gói cần khóa có mã ${head.key_id}, bạn chọn ${keys.map((k) => k.id).join(", ") || "chưa có khóa nào"}.`);
  let aes;
  try { aes = await crypto.subtle.importKey("raw", await crypto.subtle.decrypt(RSA, key.open, un64(head.key)), "AES-GCM", false, ["decrypt"]); } catch { throw bad(DAMAGED); }
  let place = at, n = 0, error = null, ended = false;
  const plain = new ReadableStream({
    async pull(out) {
      try {
        const size = new DataView(await file.slice(place, place + 4).arrayBuffer());
        if (size.byteLength !== 4 || size.getUint32(0) < 16 || size.getUint32(0) > CHUNK + 16) throw bad(DAMAGED);
        const end = place + 4 + size.getUint32(0), last = end === file.size;
        if (end > file.size) throw bad(DAMAGED);
        const box = await file.slice(place + 4, end).arrayBuffer();
        out.enqueue(new Uint8Array(await crypto.subtle.decrypt({ name: "AES-GCM", iv: iv(n), additionalData: seal(mark, n, last) }, aes, box)));
        place = end; n += 1;
        tell(place, file.size);
        if (last) { ended = true; out.close(); }
      } catch (e) { error = e instanceof PackError ? e : bad(DAMAGED); out.error(error); }
    },
  });
  let total = 0, rest = "", closed = null;
  const reader = plain.pipeThrough(new DecompressionStream("gzip")).getReader(), text = new TextDecoder("utf-8", { fatal: true });
  const take = async (line) => {
    if (closed) throw bad(DAMAGED);
    const value = JSON.parse(line);
    if (value.t === "end") closed = value; else await onLine(value, head);
  };
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      total += value.length;
      if (total > LIMITS.total) throw bad("Nội dung sau khi giải nén quá lớn. Gói bị từ chối.");
      const lines = (rest + text.decode(value, { stream: true })).split("\n");
      rest = lines.pop();
      if (rest.length > LINE_MAX) throw bad(DAMAGED);
      for (const line of lines) await take(line);
    }
    if (rest + text.decode()) throw bad(DAMAGED);
  } catch (e) {
    await reader.cancel().catch(() => {});
    throw error ?? (e instanceof PackError || !(e instanceof SyntaxError || e instanceof TypeError) ? e : bad(DAMAGED));
  }
  if (!ended || !closed) throw bad(DAMAGED);
  return { head, end: closed, bytes: total };
}

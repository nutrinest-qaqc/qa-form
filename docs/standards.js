// Tiêu chuẩn và lấy mẫu. Luôn đọc và ghi ở DB01; DB02 nhận bản sao. Quy tắc và câu báo lỗi do Database quyết định.
import { call, DB01 } from "./router.js";
import { during, filterForm, guard, pager, saved, url } from "./catalog.js";
import { goneNote, removeBox } from "./trash.js";
import { ask, badge, button, dateBox, dateValue, day, field, fill, h, lines, say, select, table, time } from "./ui.js";

const STATUSES = [["DRAFT", "Nháp"], ["REVIEW", "Chờ duyệt"], ["APPROVED", "Đã phát hành"], ["SUPERSEDED", "Đã thu hồi"], ["RETIRED", "Ngừng sử dụng"]];
const PERIODS = [["CURRENT", "Đang hiệu lực"], ["UPCOMING", "Chưa đến ngày"], ["ENDED", "Đã hết hiệu lực"]];
const SHOWS = [["", "Đang dùng"], ["history", "Lịch sử (ngừng sử dụng, thu hồi, hết hiệu lực)"], ["all", "Tất cả"]];
const TYPES = [["RANGE_NOMINAL", "Giá trị chuẩn ± dung sai"], ["RANGE_MINMAX", "Khoảng Min–Max"], ["MIN_ONLY", "Chỉ giới hạn dưới"], ["MAX_ONLY", "Chỉ giới hạn trên"], ["EXACT", "Giá trị chính xác"], ["QUALITATIVE", "Định tính"], ["FUNCTIONAL", "Chức năng"], ["REFERENCE_SAMPLE", "So mẫu chuẩn"], ["CONDITION_LOT", "Điều kiện mức lô"]];
const NSX = [["REQUIRED", "Bắt buộc với mỗi lô"], ["NOT_APPLICABLE", "Không áp dụng cho đối tượng này"]];
const MFR = [["REQUIRED", "Bắt buộc với mỗi lô"], ["OPTIONAL", "Tùy chọn"]];
const MODES = [["POOLED", "A — đánh giá gộp các lô"], ["PER_LOT", "B — đánh giá riêng từng lô"]];
const SEVERITY = [["NORMAL", "Thường"], ["TIGHTENED", "Ngặt"], ["REDUCED", "Giảm"]];
const RESULTS = { PASS: "Đạt", FAIL: "Không đạt", NA: "N/A", INCOMPLETE: "Chưa đủ dữ liệu", NO_STANDARD: "Thiếu tiêu chuẩn hoặc kế hoạch" };
export const nameOf = (list, key, none) => list.find(([k]) => k === key)?.[1] ?? none;
export const link = (href, text, cls = "btn plain small") => h("a", { href, class: cls }, text);
const std = (id, text) => h("a", { href: `#/standards/${id}` }, text);
const smp = (id, text) => h("a", { href: `#/sampling/${id}` }, text);
const span = (v) => `${day(v.from)} – ${day(v.to) || "chưa có ngày kết thúc"}`;
export const list = (title, items, cls = "note") => (items.length ? h("div", { class: cls }, h("b", {}, title), h("ul", {}, items.map((m) => h("li", {}, m)))) : null);
const comma = (nodes, none) => (nodes.length ? nodes.flatMap((n, i) => (i ? [", ", n] : [n])) : none);
export const act = (fn, p) => call(DB01, fn, { p });
export const legend = () => h("p", { class: "legend" }, h("span", { class: "key need" }, "Vàng nhạt, có *"), " bắt buộc nhập · ", h("span", { class: "key" }, "Trắng"), " không bắt buộc · ", h("span", { class: "key auto" }, "Xám"), " hệ thống tự điền");

// ------------------------------------------------------------------ màn hình nhập chung
// boxes: [[tên, nhãn, ô, gợi ý]]. Lỗi của Database hiện ngay dưới ô sai.
export function sheet(boxes) {
  const parts = {};
  for (const [name, label, el, hint] of boxes) {
    const tick = el.type === "checkbox";
    const wrap = tick ? h("div", { class: "field" }, h("label", { class: "check" }, el, label), hint ? h("small", {}, hint) : null) : field(label, el, hint);
    const error = h("small", { class: "bad", role: "alert" });
    wrap.append(error);
    parts[name] = { wrap, error, el: el.classList.contains("dt") ? el.querySelector(".qdate") : el };
  }
  const value = (el) => (el.type === "checkbox" ? el.checked : el.classList.contains("qdate") ? dateValue(el) : el.value);
  const read = () => Object.fromEntries(Object.entries(parts).map(([k, p]) => [k, value(p.el)]));
  const main = h("p", { class: "bad", role: "alert" });
  let first = JSON.stringify(read());
  return {
    parts, read, error: main, wraps: Object.values(parts).map((p) => p.wrap),
    watch: (root) => { first = JSON.stringify(read()); guard(() => root.isConnected && JSON.stringify(read()) !== first); },
    save: async (work) => {
      Object.values(parts).forEach((p) => (p.error.textContent = ""));
      main.textContent = "";
      let r;
      try {
        r = await during(work(read()));
      } catch (e) {
        const wrong = e.code === "FIELDS" && e.details && !Array.isArray(e.details) ? e.details : {};
        for (const [k, x] of Object.entries(wrong)) if (parts[k]) parts[k].error.textContent = x;
        parts[Object.keys(parts).find((k) => wrong[k])]?.el.focus();
        main.textContent = lines(e).join(" ");
        return null;
      }
      guard(null);
      return r;
    },
  };
}
export const text = (value, max, props = {}) => h("input", { value: value ?? "", maxlength: String(max), autocomplete: "off", ...props });
export const area = (value, props = {}) => h("textarea", { rows: "2", ...props }, value ?? "");
export const tick = (on) => h("input", { type: "checkbox", checked: Boolean(on) });
const number = (value) => text(value, 20, { inputmode: "decimal" });
export const pickFrom = (none, options, value) => select([["", none], ...options], value ?? "");

export function simpleForm(main, { title, boxes, back, save, lead }) {
  const s = sheet(boxes);
  fill(main, h("h1", {}, title), lead ?? null, legend(), h("section", { class: "card" }, h("div", { class: "fields" }, s.wraps)),
    h("div", { class: "bar" }, button("Lưu", async () => {
      const r = await s.save(save);
      if (!r) return;
      await saved(r.text, r.warning);
      if (main.isConnected) location.hash = r.to;
    }), link(back, "Hủy", "btn plain"), s.error));
  s.watch(main);
  return s;
}

// ------------------------------------------------------------------ phần chung của trang một phiên bản
const KEYS = { version: "Phiên bản", valid_from: "Hiệu lực từ", valid_to: "Hiệu lực đến", source: "Nguồn", source_version: "Phiên bản tài liệu nguồn", basis: "Căn cứ phạm vi riêng", note: "Ghi chú", handling: "Xử lý mẫu không đạt", mode: "Chế độ", lot_eval_mode: "Nhiều lô", nsx_rule: "Ngày sản xuất của lô", mfr_lot_rule: "Số lô nhà sản xuất", copied_from: "Sao chép từ",
  status: "Trạng thái", reason: "Lý do", replaced_by: "Được thay bằng", objects_without_standard: "Đối tượng không còn tiêu chuẩn", snapshot_sha256: "Mã bản ghi phát hành", unverified_as_in: "Dấu chưa xác minh lấy từ", scope: "Phạm vi", order: "Thứ tự", type: "Loại", criterion: "Tiêu chuẩn", unit: "Đơn vị", operators: "Toán tử", decimals: "Số lẻ hiển thị", method: "Phương pháp", sampling: "Lấy mẫu", sample_unit: "Đơn vị lấy mẫu", na_allowed: "Cho phép N/A", required: "Bắt buộc", mark: "Dấu", name: "Tên" };
const WORDS = Object.fromEntries([...STATUSES, ...TYPES, ...NSX, ...MFR, ...MODES, ...SEVERITY]);
const plain = (x) => (x === null || x === undefined || x === "" ? "—" : x === true ? "Có" : x === false ? "Không" : Array.isArray(x) ? x.map(plain).join(", ") : typeof x === "object" ? Object.entries(x).map(([k, y]) => `${k}: ${plain(y)}`).join("; ") : /^\d{4}-\d\d-\d\d$/.test(x) ? day(x) : WORDS[x] ?? String(x));
const DONE = { CREATE: "Thêm", DELETE: "Xóa", STATUS: "Đổi trạng thái" };
const history = (rows) => h("details", { class: "card" }, h("summary", {}, h("b", {}, "Lịch sử thay đổi")), rows.length ? table(["Lúc", "Người", "Việc", "Nội dung"], rows.map((a) => {
  const now = a.after ?? a.before ?? {};
  return h("tr", {}, h("td", { class: "code" }, time(a.at)), h("td", {}, a.user), h("td", {}, `${DONE[a.action] ?? "Sửa"} · ${a.id}`), h("td", {}, Object.entries(now).filter(([k, x]) => plain(x) !== "—" || (a.before && a.after && k in a.before)).map(([k, x]) => h("small", {}, h("b", {}, KEYS[k] ?? k), a.before && a.after && k in a.before ? `: ${plain(a.before[k])} → ${plain(x)}` : `: ${plain(x)}`))));
})) : h("p", { class: "help" }, "Chưa có."));
const versions = (v, to) => h("section", { class: "card" }, h("h2", {}, `Các phiên bản của ${v.code}`), table(["Phiên bản", "Hiệu lực", "Trạng thái", "Soạn", "Phê duyệt"], v.versions.map((x) => h("tr", {}, h("td", {}, x.id === v.id ? h("b", {}, `${x.version} (đang xem)`) : to(x.id, x.version)), h("td", {}, span(x)), h("td", {}, badge(x.status, x.status_name)), h("td", {}, x.author), h("td", {}, x.approver ?? "—")))));

// Gửi duyệt, trả lại, phát hành, kết thúc, thu hồi, ngừng sử dụng: hai loại phiên bản dùng chung.
function flow(v, fn, again) {
  const go = async (action, more = {}) => {
    const r = await act(fn, { id: v.id, action, row_version: v.row_version, ...more });
    await saved(r.text, r.warning);
    await again();
  };
  const reason = (action, title, messages, label) => button(title, async () => {
    const a = await ask({ title: `${title} ${v.label}?`, messages, text: "Lý do", required: true, choices: [["ok", label ?? title]] });
    if (a) await go(action, { reason: a.text });
  }, { class: "plain" });
  const c = v.can;
  const left = v.two === undefined ? [] : v.left;
  const end = dateBox("", { "aria-label": "Ngày kết thúc hiệu lực" });
  const agree = tick(false);
  const old = v.previous ?? [];
  return [c.self_block ? h("p", { class: "note" }, "Bạn đã soạn hoặc sửa phiên bản này nên không được tự kiểm tra, phê duyệt. Cần người khác có quyền phê duyệt.") : null,
    c.approve && old.length ? h("label", { class: "check" }, agree, `Kết thúc hiệu lực ${old.map(([, t]) => t).join(", ")} vào ngày trước ${day(v.from)}`) : null,
    h("p", { class: "buttons" }, c.submit ? button("Gửi kiểm tra và phê duyệt", () => go("submit")) : null, c.approve ? button("Phê duyệt và phát hành", () => go("approve", { end_previous: agree.checked })) : null,
      c.return ? reason("return", "Trả lại để sửa", []) : null, c.retire ? reason("retire", "Ngừng sử dụng bản nháp", ["Bản nháp được giữ nguyên trong lịch sử nhưng không sửa, không phát hành và không dùng để tạo mới được nữa. Thao tác không hoàn lại được."], "Ngừng sử dụng") : null),
    c.end ? h("details", {}, h("summary", {}, "Kết thúc hiệu lực hoặc thu hồi"),
      v.alone?.length ? h("p", { class: "note" }, "Không còn tiêu chuẩn phát hành nào khác cho: ", h("b", {}, v.alone.map((x) => x.join(" ")).join(", ")), ". Kết thúc hoặc thu hồi bản này thì phiếu mới của các đối tượng đó báo thiếu tiêu chuẩn và không phê duyệt được. Nên phát hành bản thay thế trước.") : null,
      left.length ? h("p", { class: "note" }, `Còn ${left.length} tiêu chuẩn đang dùng: `, h("b", {}, left.map(([, t]) => t).join(", ")), ". Đặt ngày kết thúc thì các tiêu chuẩn này vẫn dùng đúng phiên bản đã chọn, chỉ tiêu mới không chọn được nữa sau ngày đó. Chỉ thu hồi được khi không còn tiêu chuẩn nào đang dùng: hãy phát hành phiên bản tiêu chuẩn thay thế trước.") : null,
      h("div", { class: "filter" }, field("Ngày kết thúc *", end), h("p", { class: "buttons" }, button("Đặt ngày kết thúc", () => go("end", { valid_to: dateValue(end.querySelector(".qdate")) }), { class: "plain" }), left.length ? null : reason("withdraw", "Thu hồi", ["Phiếu mới sẽ không dùng được phiên bản này nữa. Phiếu cũ không bị ảnh hưởng."])))) : null];
}

// ------------------------------------------------------------------ danh sách tiêu chuẩn
const tabs = (now) => h("nav", { class: "tabs" }, [["#/standards", "Bộ tiêu chuẩn", "std"], ["#/sampling", "Kế hoạch lấy mẫu", "smp"], ["#/standards/resolve", "Thử chọn tiêu chuẩn", "try"]].map(([href, t, k]) => h("a", { href, class: k === now ? "tab on" : "tab" }, t)));

export async function standardList(main, query) {
  const p = Object.fromEntries(query);
  const v = await call(DB01, "qaf_standards", { p });
  const pick = (name, options, all = true) => select([...(all ? [["", "Tất cả"]] : []), ...options], name === "show" ? v.show : p[name] ?? "", { name });
  const input = (name, props = {}) => h("input", { name, value: p[name] ?? "", ...props });
  fill(main, h("header", { class: "head" }, h("h1", {}, "Tiêu chuẩn"), v.can_add ? link("#/standards/new", "Thêm bộ tiêu chuẩn", "btn") : null), tabs("std"),
    filterForm("standards", {}, field("Tìm", input("q", { placeholder: "Mã, tên, mô tả, nguồn" })), field("Nhóm", pick("group", [["STD01", "STD01 Nguyên liệu"], ["STD02", "STD02 Bao bì"]])), field("Nguyên liệu hoặc bao bì", input("obj")), field("Nhà cung cấp hoặc sản xuất", input("org")),
      field("Dùng cho nhà máy", pick("factory", v.factories.map(([c, n]) => [c, `${c} ${n}`]))), field("Phiên bản", input("ver")), field("Hiệu lực", pick("period", PERIODS)), field("Trạng thái", pick("status", STATUSES)), field("Hiển thị", pick("show", SHOWS, false))),
    h("p", { class: "count" }, `${v.total} phiên bản. `, v.hidden ? [`Không hiện ${v.hidden} phiên bản lịch sử: `, h("a", { href: url("standards", { ...p, show: "history", page: "" }) }, "xem lịch sử"), "."] : null),
    v.rows.length ? table(["Bộ tiêu chuẩn", "Phiên bản", "Đối tượng", "Phạm vi", "Hiệu lực", "Trạng thái"], v.rows.map((r) => h("tr", {}, h("td", {}, h("b", {}, std(r.id, r.code)), h("small", {}, r.name)), h("td", {}, std(r.id, r.version)), h("td", {}, r.objects.join(", ") || "Chưa chọn đối tượng"), h("td", {}, r.scopes.join(" | ") || "Chưa khai báo phạm vi"), h("td", {}, span(r), r.period ? h("small", {}, r.period) : null), h("td", {}, badge(r.status, r.status_name)))))
      : h("p", { class: "empty" }, "Không có phiên bản nào khớp."), pager(v, "standards", p));
}

// ------------------------------------------------------------------ một phiên bản tiêu chuẩn
const SCOPE = (c, v = {}) => [["object", "Đối tượng áp dụng *", pickFrom("— Chọn đối tượng —", c.object, v.object)], ["supplier", "Riêng cho nhà cung cấp", pickFrom("— Tất cả —", c.supplier, v.supplier)], ["manufacturer", "Riêng cho nhà sản xuất", pickFrom("— Tất cả —", c.manufacturer, v.manufacturer)],
  ["factory", "Riêng cho nhà máy", pickFrom("— Tất cả —", c.factory, v.factory), "Để “Tất cả” nếu dùng chung các nhà máy."]];
const EXCEPTION = () => ["exception", "Ngoại lệ được ưu tiên hơn tiêu chuẩn chung trong phạm vi riêng này", tick(false), "Không đánh dấu thì hai tiêu chuẩn cùng khớp một lô sẽ báo xung đột."];

function scopeForm(v, again) {
  const s = sheet([...SCOPE(v.choices), EXCEPTION()]);
  return h("details", {}, h("summary", {}, "Thêm đối tượng hoặc phạm vi"), h("div", { class: "fields" }, s.wraps), h("p", { class: "buttons" }, button("Thêm phạm vi", async () => {
    const r = await s.save((x) => act("qaf_standard_scope", { id: v.id, row_version: v.row_version, ...x }));
    if (r) { await saved(r.text); await again(); }
  }), s.error));
}

function standardLines(v, again) {
  const go = async (l, action) => { const r = await act("qaf_standard_line_action", { id: v.id, line: l.id, action, row_version: v.row_version }); if (r.text) await saved(r.text); await again(); };
  const row = (l, i) => h("tr", {}, h("td", {}, String(i + 1)), h("td", {}, h("b", {}, l.name), h("small", {}, `${l.code} · ${nameOf(TYPES, l.type)}`)),
    h("td", {}, `${l.limits}${l.unit ? ` ${l.unit}` : ""}`, l.reference ? h("small", {}, `Mẫu chuẩn: ${l.reference}`) : null, h("small", {}, `${l.required ? "Bắt buộc" : "Không bắt buộc"}${l.na ? " · cho phép N/A" : ""}`), l.note ? h("small", {}, l.note) : null),
    h("td", {}, l.sampling, l.counts ? h("small", {}, "Đạt khi số mẫu không đạt ≤ Ac") : null, l.earlier ? h("small", {}, `Bản trước (${l.earlier[0]}), chỉ để tham khảo: ${l.earlier[1]}`) : null, l.lot ? null : h("small", {}, `Đơn vị lấy mẫu: ${l.sample_unit || "chưa khai báo"}`),
      l.marks.map((m) => h("small", { class: "bad" }, `⚠ Chưa xác minh với nguồn: ${m}`)), l.problems.map((m) => h("small", { class: "bad" }, m))), h("td", {}, l.method ?? "—"),
    v.can.edit ? h("td", {}, h("div", { class: "buttons" }, link(`#/standards/${v.id}/line/${l.id}`, "Sửa"), button("↑", () => go(l, "up"), { class: "plain small", "aria-label": `Đưa ${l.name} lên`, disabled: i === 0 }), button("↓", () => go(l, "down"), { class: "plain small", "aria-label": `Đưa ${l.name} xuống`, disabled: i === v.lines.length - 1 }),
      button("Bỏ", async () => { if (await ask({ title: `Bỏ chỉ tiêu “${l.name}” khỏi bản Nháp?`, choices: [["ok", "Bỏ chỉ tiêu"]] })) await go(l, "delete"); }, { class: "plain small" }))) : null);
  return h("section", { class: "card" }, h("header", { class: "head" }, h("h2", {}, `Chỉ tiêu (${v.lines.length})`), v.can.edit ? link(`#/standards/${v.id}/line/new`, "Thêm chỉ tiêu", "btn small") : null),
    v.lines.length ? table(["#", "Chỉ tiêu", "Tiêu chuẩn", "Lấy mẫu và đánh giá", "Phương pháp", ...(v.can.edit ? [""] : [])], v.lines.map(row)) : h("p", { class: "help" }, "Chưa có chỉ tiêu."));
}

export async function standardPage(main, id) {
  const v = await call(DB01, "qaf_standard", { p_id: Number(id) });
  const again = () => standardPage(main, id);
  const c = v.can;
  const row = (label, value) => [h("dt", {}, label), h("dd", {}, value || "—")];
  fill(main, h("p", {}, h("a", { href: "#/standards" }, "‹ Danh sách tiêu chuẩn")), goneNote("standard", v.code, v, again),
    h("section", { class: "card" }, h("header", { class: "head" }, h("h1", {}, `${v.label} — ${v.name} `, badge(v.status, v.status_name)), h("div", { class: "buttons" }, c.edit ? link(`#/standards/${v.id}/edit`, "Sửa thông tin") : null, c.name ? link(`#/standards/${v.id}/name?set=${v.set}`, "Sửa tên, mô tả") : null, link(`#/standards/${v.id}/trial`, "Thử đánh giá"), link(url("standards/resolve", { assume: v.open ? v.id : "" }), "Thử chọn tiêu chuẩn"),
      c.copy ? link(url("standards/new", { copy: v.id }), "Sao chép thành bộ khác") : null, c.clone ? link(`#/standards/${v.id}/clone?set=${v.set}`, "Tạo phiên bản mới", "btn small") : null)),
      h("dl", {}, row("Nhóm", `${v.group} ${v.group_name}`), row("Hiệu lực", `${span(v)}${v.period ? ` · ${v.period}` : ""}`), v.description ? row("Mô tả", v.description) : null, row("Nguồn", v.source), v.basis ? row("Căn cứ phạm vi riêng", v.basis) : null, row("Ngày sản xuất của lô", nameOf(NSX, v.nsx_rule, "Chưa khai báo, coi như bắt buộc")), row("Số lô nhà sản xuất", nameOf(MFR, v.mfr_lot_rule, "Chưa khai báo, không bắt buộc")),
        v.lot_eval_mode ? row("Nhiều lô", `${nameOf(MODES, v.lot_eval_mode)} (chỉ ghi nhận; mọi phiếu đang được kiểm tra gộp theo A)`) : null, v.note ? row("Ghi chú", v.note) : null, row("Soạn", v.author), v.approver ? row("Kiểm tra, phê duyệt", `${v.approver}, ${time(v.approved_at)}`) : null),
      v.status === "RETIRED" ? h("p", { class: "note" }, "Phiên bản này đã ngừng sử dụng, chỉ để xem lại. Muốn dùng lại nội dung, hãy tạo phiên bản mới từ bản này rồi kiểm tra và phê duyệt như mọi phiên bản khác.") : null,
      list("Chưa phát hành được:", v.problems, "note bad"), list("Cần xem lại:", v.warnings), flow(v, "qaf_standard_action", again)),
    h("section", { class: "card" }, h("h2", {}, "Đối tượng và phạm vi áp dụng"), v.scopes.length ? table(["Đối tượng", "Phạm vi", ...(c.edit ? [""] : [])], v.scopes.map((x) => h("tr", {}, h("td", {}, x.object), h("td", {}, x.where), c.edit ? h("td", {}, button("Bỏ", async () => {
      const r = await act("qaf_standard_scope", { id: v.id, remove: x.id, row_version: v.row_version });
      await saved(r.text);
      await again();
    }, { class: "plain small" })) : null))) : h("p", { class: "help" }, "Chưa chọn đối tượng."), v.choices ? scopeForm(v, again) : null),
    standardLines(v, again),
    v.snapshot ? h("section", { class: "card" }, h("h2", {}, "Bản ghi phát hành"), h("p", {}, "Hệ thống đã lưu nguyên tên chỉ tiêu, đơn vị, giới hạn, kế hoạch lấy mẫu tại thời điểm phát hành."), h("small", {}, `Quy tắc ${v.snapshot.rule} · SHA-256: ${String(v.snapshot.sha).slice(0, 16)}…`), v.snapshot.renamed.length ? h("p", { class: "note" }, h("b", {}, "Tên trong Danh mục đã đổi sau khi phát hành: "), v.snapshot.renamed.join("; ")) : null) : null,
    versions(v, std), history(v.history), removeBox("standard", v.code, v, "#/standards"));
}

// ------------------------------------------------------------------ thêm, sửa thông tin tiêu chuẩn
const VERSION = (v) => [["version_label", "Phiên bản *", text(v.version_label, 20)], ["valid_from", "Hiệu lực từ *", dateBox(v.valid_from)], ["valid_to", "Hiệu lực đến", dateBox(v.valid_to), "Để trống nếu chưa có ngày kết thúc."], ["source_reference", "Nguồn hoặc căn cứ của tiêu chuẩn *", area(v.source_reference), "Tên, số tài liệu, ngày, mục."]];
const RULES = (v) => [["exception_basis", "Căn cứ khi thu hẹp phạm vi", area(v.exception_basis), "Bắt buộc nếu riêng cho nhà cung cấp, nhà sản xuất hoặc nhà máy."], ["nsx_rule", "Ngày sản xuất của lô", pickFrom("— Chưa khai báo —", NSX, v.nsx_rule), "Chỉ chọn “Không áp dụng” khi đối tượng thật sự không quản lý theo ngày sản xuất."],
  ["mfr_lot_rule", "Số lô nhà sản xuất", pickFrom("— Chưa khai báo —", MFR, v.mfr_lot_rule), "Độc lập với số lô tự động (tạo từ ngày sản xuất)."], ["lot_eval_mode", "Khi phiếu có nhiều lô", pickFrom("— Chưa chọn —", MODES, v.lot_eval_mode), "Mọi phiếu đang được kiểm tra gộp (A). B chưa triển khai: chọn B chỉ được ghi lại."], ["note", "Ghi chú", area(v.note)]];

export async function standardForm(main, key) {
  const f = await call(DB01, "qaf_standard_form", { p: key });
  const v = f.values;
  const save = (values) => act("qaf_standard_save", { ...key, row_version: f.row_version, values }).then((r) => ({ ...r, to: `#/standards/${r.id}` }));
  const back = f.back ? `#/standards/${f.back}` : f.copy ? `#/standards/${f.copy}` : "#/standards";
  if (f.mode === "name") return simpleForm(main, { title: f.title, back, save, boxes: [["name", "Tên bộ tiêu chuẩn *", text(v.name, 300)], ["description", "Mô tả", area(v.description)]] });
  if (f.mode !== "new") return simpleForm(main, { title: f.title, back, save, boxes: [...VERSION(v), ...RULES(v)] });
  const s = simpleForm(main, { title: f.title, back, save, lead: h("p", { class: "help" }, "Mã STD…-… do hệ thống tự cấp khi lưu, không đổi và không dùng lại. Thêm chỉ tiêu ở bước sau."),
    boxes: [["group", "Nhóm tiêu chuẩn *", pickFrom("— Chọn nhóm —", f.groups, v.group)], ["name", "Tên bộ tiêu chuẩn *", text("", 300)], ["description", "Mô tả", area("")], ...SCOPE(f.choices), EXCEPTION(), ...VERSION(v), ...RULES(v)] });
  const { group, object } = s.parts;
  const offer = () => object.el.replaceChildren(h("option", { value: "" }, group.el.value ? "— Chọn đối tượng —" : "— Chọn nhóm trước —"), ...(f.choices[group.el.value] ?? []).map(([k, t]) => h("option", { value: k }, t)));
  group.el.addEventListener("change", offer);
  offer();
  s.watch(main);
  return s;
}

// ------------------------------------------------------------------ một chỉ tiêu
const SHAPE = { RANGE_NOMINAL: ["nominal", "tol_minus", "tol_plus", "lower_op", "upper_op"], RANGE_MINMAX: ["lower_op", "limit_min", "upper_op", "limit_max"], MIN_ONLY: ["lower_op", "limit_min"], MAX_ONLY: ["upper_op", "limit_max"], EXACT: ["exact_value"] };
const LIMITS = ["nominal", "tol_minus", "tol_plus", "lower_op", "limit_min", "upper_op", "limit_max", "exact_value"];
// Cộng đúng theo số lẻ, chỉ để xem trước.
function plus(a, b, sign) {
  const [x, y] = [a, b].map((t) => t.trim().replace(",", "."));
  if (![x, y].every((t) => /^-?\d+(\.\d+)?$/.test(t))) return "?";
  const k = 10 ** Math.max(...[x, y].map((t) => (t.split(".")[1] ?? "").length));
  return String((Math.round(x * k) + sign * Math.round(y * k)) / k);
}

export async function lineForm(main, id, lineId) {
  const f = await call(DB01, "qaf_standard_line_form", { p: { id: Number(id), ...(lineId === "new" ? {} : { line: Number(lineId) }) } });
  const v = f.values;
  const auto = h("div", { class: "field auto" }, h("span", {}, "Số mẫu, Ac, Re (tự động)"), h("b", {}, "—"), h("small", {}));
  const s = sheet([["indicator", "Chỉ tiêu *", pickFrom("— Chọn chỉ tiêu —", f.indicators, v.indicator)], ["condition_type", "Loại tiêu chuẩn *", pickFrom("— Chọn loại —", TYPES, v.condition_type)], ["uom", "Đơn vị đo *", pickFrom("— Chọn đơn vị —", f.units, v.uom)],
    ["nominal", "Giá trị chuẩn *", number(v.nominal)], ["tol_minus", "Dung sai (−) *", number(v.tol_minus)], ["tol_plus", "Dung sai (+) *", number(v.tol_plus)], ["lower_op", "Toán tử giới hạn dưới", select([["1", "≥ (gồm giá trị giới hạn)"], ["0", "> (không gồm giá trị giới hạn)"]], v.lower_op)], ["limit_min", "Giới hạn dưới *", number(v.limit_min)],
    ["upper_op", "Toán tử giới hạn trên", select([["1", "≤ (gồm giá trị giới hạn)"], ["0", "< (không gồm giá trị giới hạn)"]], v.upper_op)], ["limit_max", "Giới hạn trên *", number(v.limit_max)], ["exact_value", "Giá trị chính xác *", number(v.exact_value)], ["display_decimals", "Số chữ số thập phân khi hiển thị", number(v.display_decimals), "Chỉ để hiển thị. Hệ thống so sánh bằng giá trị đã nhập, không làm tròn."],
    ["criterion_text", "Nội dung tiêu chuẩn (chép từ nguồn) *", area(v.criterion_text)], ["reference_sample_ref", "Tham chiếu mẫu chuẩn *", area(v.reference_sample_ref)],
    ["sampling", "Phương thức lấy mẫu *", pickFrom("— Chọn —", [["SM01", "SM01 — Lấy mẫu cố định"], ["SM02", "SM02 — Lấy mẫu AQL kế hoạch đơn"]], v.sampling)], ["fixed_n", "Số mẫu cố định *", number(v.fixed_n)], ["accept_rule", "Quy tắc chấp nhận *", pickFrom("— Chọn quy tắc —", [["ALL", "Tất cả mẫu phải đạt"], ["COUNT", "Đếm số mẫu không đạt, so với Ac/Re"]], v.accept_rule)],
    ["fixed_ac", "Ac — số mẫu không đạt nhiều nhất vẫn chấp nhận *", number(v.fixed_ac)], ["fixed_re", "Re — số mẫu không đạt từ đó là không đạt *", number(v.fixed_re)], ["aql_set", "Bộ bảng AQL và phiên bản *", pickFrom(f.sets.length ? "— Chọn bộ đã phát hành —" : "— Chưa có bộ bảng nào đang hiệu lực —", f.sets.map((x) => [x.id, x.label]), v.aql_set)],
    ["code_letter", "Mã cỡ mẫu (Inspection Level) *", h("select"), "Mã chữ cỡ mẫu A–R, không phải mức kiểm tra I, II, III."], ["aql", "Mức AQL *", h("select")], ["sample_uom", "Đơn vị lấy mẫu", pickFrom("— Chưa khai báo —", f.units, v.sample_uom), "Một mẫu lấy từ đơn vị nào: chai, bao, thùng… Bắt buộc khi phát hành tiêu chuẩn thật."],
    ["sample_amount", "Khối lượng hoặc thể tích mỗi mẫu", number(v.sample_amount)], ["sample_amount_uom", "Đơn vị khối lượng, thể tích mẫu", pickFrom("— Chọn đơn vị —", f.units, v.sample_amount_uom)], ["method_text", "Phương pháp kiểm tra", area(v.method_text)], ["na_allowed", "Cho phép N/A", tick(v.na_allowed)], ["required_for_approval", "Mức độ: bắt buộc có kết quả khi duyệt", tick(v.required_for_approval)], ["note", "Ghi chú", area(v.note)]]);
  s.parts.aql.wrap.after(auto);
  const at = (k) => s.parts[k].el.value.trim();
  const label = (k) => s.parts[k].el.selectedOptions[0]?.text ?? "";
  const show = (names, on) => names.forEach((k) => (s.parts[k].wrap.hidden = !on));
  const preview = h("b", {}, "—");
  const plan = h("b", {}, "—");
  let turn = 0;
  let asked = "";
  const lists = (letter, aql) => {
    const set = f.sets.find((x) => String(x.id) === at("aql_set"));
    s.parts.code_letter.el.replaceChildren(h("option", { value: "" }, "— Chọn mã —"), ...(set?.letters ?? []).map(([l, n]) => h("option", { value: l }, `${l} — ${n} mẫu`)));
    s.parts.aql.el.replaceChildren(h("option", { value: "" }, "— Chọn theo nguồn, không có mặc định —"), ...(set?.levels ?? []).map((a) => h("option", { value: a }, a)));
    s.parts.code_letter.el.value = letter ?? "";
    s.parts.aql.el.value = aql ?? "";
  };
  const [, autoText, autoNote] = auto.children;
  const look = async () => {
    const key = [at("aql_set"), at("code_letter"), at("aql")];
    if (key.join("|") === asked) return;
    asked = key.join("|");
    const now = ++turn;
    autoNote.textContent = "";
    if (key.some((x) => !x)) { autoText.textContent = plan.textContent = "Chọn bộ bảng, mã cỡ mẫu và mức AQL"; return; }
    autoText.textContent = plan.textContent = "Đang tra…";
    const k = await call(DB01, "qaf_sampling_lookup", { p_id: Number(key[0]), p_letter: key[1], p_aql: key[2] }).catch((e) => ({ error: e.message, lost: true }));
    if (now !== turn) return;
    if (k.lost) asked = "";
    autoText.textContent = plan.textContent = k.error || `${k.n} mẫu · Ac ${k.ac} / Re ${k.re}`;
    autoNote.textContent = k.error ? "Lưu nháp được, chưa phát hành được." : k.use_letter !== k.letter ? `Mã đã chọn ${k.letter}; bảng nguồn yêu cầu chuyển sang mã ${k.use_letter} nên số mẫu thực tế là ${k.n}.` : `Mã đã chọn và áp dụng: ${k.letter}.`;
  };
  const draw = () => {
    const t = at("condition_type");
    const parts = SHAPE[t] ?? [];
    const lot = t === "CONDITION_LOT";
    show(LIMITS, false);
    show(parts, true);
    show(["uom", "display_decimals"], parts.length > 0);
    show(["criterion_text"], Boolean(t) && !parts.length);
    show(["reference_sample_ref"], t === "REFERENCE_SAMPLE");
    s.parts.criterion_text.wrap.classList.toggle("need", t !== "REFERENCE_SAMPLE");
    s.parts.criterion_text.wrap.firstChild.textContent = `Nội dung tiêu chuẩn (chép từ nguồn)${t === "REFERENCE_SAMPLE" ? "" : " *"}`;
    const how = lot || !t ? "" : at("sampling");
    show(["sampling"], Boolean(t) && !lot);
    show(["sample_uom", "sample_amount", "sample_amount_uom"], !lot);
    show(["fixed_n", "accept_rule"], how === "SM01");
    show(["fixed_ac", "fixed_re"], how === "SM01" && at("accept_rule") === "COUNT");
    show(["aql_set", "code_letter", "aql"], how === "SM02");
    auto.hidden = how !== "SM02";
    const q = (k) => at(k) || "?";
    const lo = at("lower_op") === "0" ? "> " : "≥ ";
    const hi = at("upper_op") === "0" ? "< " : "≤ ";
    const words = { RANGE_NOMINAL: () => `${q("nominal")} (−${q("tol_minus")} / +${q("tol_plus")}): ${lo}${plus(at("nominal"), at("tol_minus"), -1)} và ${hi}${plus(at("nominal"), at("tol_plus"), 1)}`, RANGE_MINMAX: () => `${lo}${q("limit_min")} và ${hi}${q("limit_max")}`, MIN_ONLY: () => lo + q("limit_min"), MAX_ONLY: () => hi + q("limit_max"), EXACT: () => `= ${q("exact_value")}` }[t];
    preview.textContent = words ? words() + (at("uom") ? ` ${label("uom").replace(/^\S+ — /, "")}` : "") : at("criterion_text") || at("reference_sample_ref") || "—";
    if (how === "SM02") look();
    else { asked = ""; turn += 1; plan.textContent = how === "SM01" ? `${q("fixed_n")} mẫu cố định · ${at("accept_rule") === "ALL" ? "tất cả mẫu phải đạt" : at("accept_rule") === "COUNT" ? `Ac ${q("fixed_ac")} / Re ${q("fixed_re")}` : "chưa chọn quy tắc"}` : lot ? "Không lấy mẫu (mức lô)" : "—"; }
  };
  lists(v.code_letter, v.aql);
  s.parts.aql_set.el.addEventListener("change", () => lists());
  s.parts.fixed_ac.el.addEventListener("input", () => { if (/^\d+$/.test(at("fixed_ac"))) s.parts.fixed_re.el.value = String(Number(at("fixed_ac")) + 1); });

  const save = async (more) => {
    const r = await s.save((values) => act("qaf_standard_line_save", { id: f.id, ...(f.line ? { line: f.line } : {}), row_version: f.row_version, values }));
    if (!r) return;
    await saved(r.text, r.warnings.join(" "));
    if (!main.isConnected) return;
    if (more) await lineForm(main, id, "new");
    else location.hash = `#/standards/${f.id}`;
  };
  // Thêm nhanh chỉ tiêu, đơn vị mà không rời màn hình, nên không mất phần đang nhập.
  const quick = async (type, name, boxes) => {
    const { attrs } = await act("qaf_standard_quick", { type, ask: true });
    const x = sheet([["name", `Tên ${name} *`, text("", 300)], ["short_name", "Tên viết tắt", text("", 100)], ...attrs.map((a) => [`attr_${a.key}`, a.label, a.options ? pickFrom("—", a.options, "") : text("", 200)]), ["note", "Ghi chú", area("")]]);
    const dialog = h("dialog", { onclose: () => dialog.remove() }, h("h2", {}, `Thêm ${name} vào Danh mục`), x.wraps, x.error, h("p", { class: "buttons" }, button("Thêm", async () => {
      let r;
      try {
        const values = x.read();
        r = await act("qaf_standard_quick", { type, name: values.name, short_name: values.short_name, note: values.note, attrs: Object.fromEntries(attrs.map((a) => [a.key, values[`attr_${a.key}`]])) });
      } catch (e) {
        for (const [k, p] of Object.entries(x.parts)) p.error.textContent = (e.code === "FIELDS" && e.details?.[k]) || "";
        x.error.textContent = lines(e).join(" ");
        return;
      }
      boxes.forEach((k, i) => { const o = h("option", { value: r.code }, r.label); s.parts[k].el.append(o); if (!i) s.parts[k].el.value = r.code; });
      dialog.close();
      draw();
      await saved(r.text);
    }), h("button", { type: "button", class: "plain", onclick: () => dialog.close() }, "Đóng")));
    document.body.append(dialog);
    dialog.showModal();
  };
  const form = h("div", { class: "fields", oninput: draw, onchange: draw }, s.wraps);
  s.parts.aql.wrap.after(auto);
  fill(main, h("h1", {}, `${f.line ? "Sửa" : "Thêm"} chỉ tiêu — ${f.label}`), f.can_quick ? h("p", { class: "buttons" }, h("span", { class: "help" }, "Không thấy trong danh sách?"), button("Thêm chỉ tiêu mới", () => quick("PAR", "chỉ tiêu", ["indicator"]), { class: "plain small" }), button("Thêm đơn vị mới", () => quick("UOM", "đơn vị", ["uom", "sample_uom", "sample_amount_uom"]), { class: "plain small" })) : null,
    f.earlier ? h("p", { class: "note" }, `Bản trước (${f.earlier.version}), chỉ để tham khảo: ${f.earlier.limits}${f.earlier.unit ? ` ${f.earlier.unit}` : ""} · ${f.earlier.sampling}. Hãy khai báo theo tài liệu nguồn.`) : null, legend(), h("section", { class: "card" }, form),
    h("section", { class: "card" }, h("dl", {}, h("dt", {}, "Xem trước tiêu chuẩn"), h("dd", {}, preview), h("dt", {}, "Lấy mẫu và đánh giá"), h("dd", {}, plan))),
    h("div", { class: "bar" }, button("Lưu", () => save(false)), f.line ? null : button("Lưu và thêm chỉ tiêu nữa", () => save(true), { class: "plain" }), link(`#/standards/${f.id}`, "Hủy", "btn plain"), s.error));
  draw();
  s.watch(main);
}

// ------------------------------------------------------------------ thử đánh giá, thử chọn (không lưu gì)
export async function trialPage(main, id) {
  const v = await call(DB01, "qaf_standard", { p_id: Number(id) });
  const qty = h("input", { inputmode: "decimal" });
  const end = h("div", { role: "status" });
  const cards = v.lines.map((l, i) => {
    const boxes = l.lot ? [["Kết quả", select([["", "Chưa kiểm tra"], ["PASS", "Đạt"], ["FAIL", "Không đạt"], ...(l.na ? [["NA", "N/A"]] : [])], "")]] : l.result === "NUMERIC" ? [[`Giá trị thử, cách nhau bằng dấu chấm phẩy${l.na ? "; nhận cả N/A" : ""}`, h("input", { placeholder: "ví dụ 12,1; 12,4; 11,9" })]]
      : [["Số mẫu đạt", h("input", { inputmode: "numeric" })], ["Số mẫu không đạt", h("input", { inputmode: "numeric" })], ...(l.na ? [["Số mẫu N/A", h("input", { inputmode: "numeric" })]] : [])];
    const out = h("div");
    return { l, out, read: () => (l.lot || l.result === "NUMERIC" ? boxes[0][1].value : boxes.map(([, el]) => el.value)), node: h("section", { class: "card" }, h("h2", {}, `${i + 1}. ${l.name}`), h("p", {}, `Tiêu chuẩn: ${l.limits}${l.unit ? ` ${l.unit}` : ""} · Lấy mẫu: ${l.sampling}`), h("div", { class: "fields" }, boxes.map(([t, el]) => field(t, el))), out) };
  });
  fill(main, h("p", {}, h("a", { href: `#/standards/${v.id}` }, `‹ ${v.label}`)), h("h1", {}, `Thử đánh giá — ${v.label} `, badge(v.status, v.status_name)), h("p", { class: "help" }, "Dùng đúng bộ máy đánh giá của phiếu. Không lưu gì và không tạo phiếu."),
    h("div", { class: "filter" }, field("Cỡ lô thử (theo đơn vị lấy mẫu)", qty)), cards.length ? cards.map((c) => c.node) : h("p", { class: "empty" }, "Chưa có chỉ tiêu để thử."),
    h("div", { class: "bar" }, button("Tính thử", async () => {
      const r = await act("qaf_standard_trial", { id: v.id, qty: qty.value, values: Object.fromEntries(cards.map((c) => [c.l.id, c.read()])) });
      r.rows.forEach((x, i) => fill(cards[i].out, h("p", { class: `r-${x.result}` }, h("b", {}, RESULTS[x.result])), x.cells.length ? h("div", { class: "cells" }, x.cells.map(([t, j]) => h("span", { class: `cell j-${j ?? ""}` }, t))) : null, x.plan ? h("small", {}, `Kế hoạch: ${x.plan}`) : cards[i].l.lot ? null : h("small", { class: "bad" }, "Không xác định được kế hoạch lấy mẫu"), x.errors.map((m) => h("small", { class: "bad" }, m)), x.note ? h("small", {}, x.note) : null));
      fill(end, h("p", { class: r.suggested === "ACCEPT" ? "msg good" : "note" }, h("b", {}, "Kết luận đề xuất: "), r.suggested === "ACCEPT" ? "Đạt. " : null, r.note, h("small", {}, "Kết luận chính thức luôn do người có thẩm quyền chọn.")));
    }), end));
}

export async function resolvePage(main, query) {
  const f = await call(DB01, "qaf_standard_resolve", { p: { assume: query.get("assume") } });
  const s = sheet([...SCOPE(f.choices, f.values), ["on", "Ngày áp dụng *", dateBox(f.values.on)], ["qty", "Cỡ lô (theo đơn vị lấy mẫu)", number("")]]);
  const end = h("div", { role: "status" });
  fill(main, h("h1", {}, "Thử chọn tiêu chuẩn"), tabs("try"), h("p", { class: "help" }, "Cho biết hệ thống sẽ áp dụng tiêu chuẩn nào cho một lô. Không lưu gì."), f.assume ? h("p", { class: "note" }, "Đang giả định ", std(...f.assume), " đã được phát hành.") : null,
    h("section", { class: "card" }, h("div", { class: "fields" }, s.wraps), h("p", { class: "buttons" }, button("Thử chọn", async () => {
      fill(end);
      const r = await s.save((x) => act("qaf_standard_resolve", { ...x, assume: f.assume?.[0] }));
      if (!r) return;
      const v = r.version;
      fill(end, h("section", { class: "card" }, r.state === "OK" ? h("p", { class: "msg good" }, "Tìm thấy: ", std(v.id, `${v.code} ${v.version}`), ` — ${v.name} (từ ${day(v.from)})`) : r.state === "MISSING" ? h("p", { class: "note" }, h("b", {}, "Thiếu tiêu chuẩn: "), `không có bộ ${r.group} nào đã phát hành đúng đối tượng và phạm vi vào ngày này. Phiếu lưu nháp được nhưng không phê duyệt chính thức được.`)
        : h("p", { class: "note bad" }, h("b", {}, "Xung đột: "), `có ${r.candidates.length} tiêu chuẩn cùng khớp và hệ thống không tự chọn: `, comma(r.candidates.map((c) => std(...c))), ". Phiếu lưu nháp được nhưng không phê duyệt chính thức được."),
      r.plans.length ? table(["Chỉ tiêu", "Tiêu chuẩn", "Kế hoạch lấy mẫu"], r.plans.map((x) => h("tr", {}, h("td", {}, x.name), h("td", {}, `${x.limits}${x.unit ? ` ${x.unit}` : ""}`), h("td", {}, x.plan ?? (x.lot ? "Không lấy mẫu (mức lô)" : h("span", { class: "bad" }, `Chưa xác định được${s.read().qty ? ": bảng không có dòng cho cỡ lô này" : ": hãy nhập cỡ lô"}`)))))) : null));
    }), s.error)), end);
}

// ------------------------------------------------------------------ kế hoạch lấy mẫu
export async function samplingList(main, query) {
  const p = Object.fromEntries(query);
  const v = await call(DB01, "qaf_sampling_list", { p });
  const fixed = v.fixed;
  fill(main, h("header", { class: "head" }, h("h1", {}, "Kế hoạch lấy mẫu"), v.can_add ? link("#/sampling/new", "Tạo bộ bảng AQL", "btn") : null), tabs("smp"),
    filterForm("sampling", {}, field("Tìm", h("input", { name: "q", value: p.q ?? "", placeholder: "Mã, tên, chỉ tiêu" })), field("Hiển thị", select(SHOWS, v.show, { name: "show" }))),
    h("section", { class: "card" }, h("h2", {}, "SM02 — Lấy mẫu AQL kế hoạch đơn"), h("p", { class: "help" }, "Mỗi bộ có phiên bản và gồm hai bảng: Bảng 1 mã chữ → số mẫu, Bảng 2 mã chữ × mức AQL → Ac/Re. Người soạn chọn mã chữ và mức AQL tại chỉ tiêu; hệ thống tra số mẫu, Ac, Re và không chọn mã theo cỡ lô."),
      v.rows.length ? table(["Mã", "Tên bộ bảng", "Phiên bản", "Hiệu lực", "Trạng thái", "Nguồn tài liệu", "Cảnh báo", ""], v.rows.map((r) => h("tr", { class: r.old ? "old" : "" }, h("td", { class: "code" }, smp(r.id, r.code)), h("td", {}, r.name), h("td", {}, smp(r.id, r.version)), h("td", {}, span(r), r.ended ? h("small", {}, "Đã hết hiệu lực") : null), h("td", {}, badge(r.status, r.status_name)), h("td", { title: r.source }, r.source.length > 120 ? `${r.source.slice(0, 119)}…` : r.source, r.source_version ? h("small", {}, r.source_version) : null),
        h("td", {}, r.old ? ["Dạng cũ, chỉ để đọc hồ sơ lịch sử.", r.left.length ? h("small", { class: "bad" }, `Còn ${r.left.length} tiêu chuẩn đang dùng: ${r.left.join(", ")}`) : null] : [v.real ? null : "Chỉ dùng cho FAKE", r.todo ? h("small", { class: "bad" }, `⚠ Nguồn chưa xác minh: ${r.todo} nội dung`) : null, r.source_version ? null : h("small", { class: "bad" }, "Chưa ghi phiên bản tài liệu nguồn")]), h("td", {}, r.next ? link(`#/sampling/${r.id}/clone?set=${r.set}`, "Phiên bản mới") : null)))) : h("p", { class: "empty" }, "Không có bộ bảng nào khớp."),
      v.hidden ? h("p", { class: "help" }, `Không hiện ${v.hidden} phiên bản lịch sử: `, h("a", { href: url("sampling", { q: p.q, show: "history" }) }, "xem lịch sử"), ".") : null),
    fixed ? h("section", { class: "card" }, h("h2", {}, "SM01 — Lấy mẫu cố định"), h("p", { class: "help" }, "Số mẫu khai báo trực tiếp tại từng chỉ tiêu của tiêu chuẩn, không thay đổi theo cỡ lô. Muốn đổi, tạo phiên bản tiêu chuẩn mới."),
      h("p", { class: "count" }, `${fixed.total} phiên bản tiêu chuẩn, ${fixed.lines} chỉ tiêu dùng SM01`), fixed.rows.length ? table(["Tiêu chuẩn", "Phiên bản", "Hiệu lực", "Trạng thái", "Chỉ tiêu, số mẫu và cách đánh giá"], fixed.rows.map((r) => h("tr", {}, h("td", {}, std(r.id, r.code), h("small", {}, r.name)), h("td", {}, r.version), h("td", {}, span(r), r.period ? h("small", {}, r.period) : null), h("td", {}, badge(r.status, r.status_name)), h("td", {}, r.lines.map((l) => h("small", {}, `${l.name}: ${l.text}`)))))) : null, pager(fixed, "sampling", p)) : null);
}

export async function samplingForm(main, key) {
  const f = await call(DB01, "qaf_sampling_form", { p: key });
  const v = f.values;
  return simpleForm(main, { title: f.title, back: f.id ?? f.clone ? `#/sampling/${f.id ?? f.clone}` : "#/sampling", lead: h("p", { class: "help" }, "Kiểu kế hoạch: một lần. Hệ thống không tự chuyển chế độ kiểm tra và không tự điền giá trị AQL nào."),
    boxes: [...(f.named ? [["name", "Tên bộ bảng *", text(v.name, 300)]] : []), ...VERSION(v), ["source_version", "Phiên bản của tài liệu nguồn", text(v.source_version, 200)], ["inspection_mode", "Chế độ kiểm tra của bảng *", pickFrom("— Chọn —", SEVERITY, v.inspection_mode)], ["handling", "Xử lý mẫu không đạt", area(v.handling)], ["note", "Ghi chú", area(v.note)]],
    save: (values) => act("qaf_sampling_save", { ...values, ...key, row_version: f.row_version }).then((r) => ({ ...r, to: `#/sampling/${r.id}` })) });
}

const cellClass = (x) => (x.na ? "na" : !x.text || x.error ? "no" : x.moves ? "mv" : "");
function samplingTables(v, again) {
  const edit = v.can.edit;
  const send = async (op, data, words) => {
    await act("qaf_sampling_tables", { id: v.id, op, row_version: v.row_version, data });
    guard(null);
    await saved(words);
    await again();
  };
  const small = (value, name, props = {}) => h("input", { value: value ?? "", "aria-label": name, autocomplete: "off", ...props });
  const letters = v.letters.map((l) => ({ l, n: small(l.n, `Số mẫu của mã ${l.letter}`, { inputmode: "numeric" }), o: small(l.order, `Thứ tự của mã ${l.letter}`, { inputmode: "numeric" }), t: small(l.note, `Ghi chú của mã ${l.letter}`), x: h("input", { type: "checkbox", "aria-label": `Bỏ mã ${l.letter}` }) }));
  const more = area("", { rows: "3", placeholder: "A 2\nB 3" });
  const level = small("", "Thêm mức AQL", { placeholder: "0,65; 1; 2,5" });
  const drop = select(v.levels.map((a) => [a, a]), v.levels[0]);
  const grid = v.cells.map((cs) => cs.map((x) => (edit ? small(x.text, "") : null)));
  const bad = (l, i) => v.marks.some((m) => m.letter === l.letter && m.aql === v.levels[i]);
  const paste = (event) => {                                              // dán cả khối ô từ Excel
    const block = event.clipboardData.getData("text").replace(/\r/g, "").replace(/\n+$/, "");
    const row = grid.findIndex((r) => r.includes(event.target));
    if (row < 0 || !/[\t\n]/.test(block)) return;
    event.preventDefault();
    const col = grid[row].indexOf(event.target);
    block.split("\n").forEach((line, r) => line.split("\t").forEach((x, c) => { const el = grid[row + r]?.[col + c]; if (el) el.value = x.trim(); }));
  };
  const was = JSON.stringify([letters.map((r) => [r.n.value, r.o.value, r.t.value]), grid.map((r) => r.map((el) => el?.value))]);
  const root = h("div", {}, h("section", { class: "card" }, h("h2", {}, "Bảng 1 — Mã cỡ mẫu"), h("p", { class: "help" }, "A–R là mã chữ cỡ mẫu (Sample Size Code Letter), không phải mức kiểm tra I, II, III. Hệ thống không tra mã chữ theo cỡ lô."),
    letters.length ? table(["Mã", "Số lượng mẫu", "Thứ tự", "Ghi chú", ...(edit ? ["Bỏ"] : [])], letters.map((r) => h("tr", {}, h("td", {}, h("b", {}, r.l.letter)), edit ? [h("td", { class: "need" }, r.n), h("td", { class: "need" }, r.o), h("td", {}, r.t), h("td", {}, r.x)] : [h("td", {}, String(r.l.n)), h("td", {}, String(r.l.order)), h("td", {}, r.l.note ?? "")]))) : h("p", { class: "help" }, "Chưa có mã."),
    edit && letters.length ? button("Lưu Bảng 1", () => send("letters", Object.fromEntries(letters.map((r) => [r.l.id, [r.n.value, r.o.value, r.t.value, r.x.checked]])), "Đã lưu Bảng 1.")) : null,
    edit ? h("div", {}, field("Thêm mã: mỗi dòng một mã và số mẫu (gõ hoặc dán hai cột từ Excel)", more), h("p", {}, button("Thêm mã", () => send("add_letters", more.value, "Đã thêm mã."), { class: "plain" }))) : null),
  h("section", { class: "card" }, h("h2", {}, "Bảng 2 — Mức AQL"), h("p", { class: "help" }, "Mỗi ô là Ac/Re. →F nghĩa là nguồn yêu cầu chuyển sang kế hoạch của mã F (số mẫu, Ac, Re đều theo mã F). N/A nghĩa là nguồn ghi không áp dụng.", edit ? " Nhập 1/2, →F (gõ F cũng được) hoặc N/A; chỗ nguồn không rõ thì để trống. Có thể dán cả khối ô từ Excel vào ô đầu tiên." : null),
    h("p", { class: "legend" }, [["", "Ac/Re trực tiếp"], ["mv", "Chuyển mã"], ["na", "Không áp dụng"], ["no", "Thiếu hoặc sai"], ...(v.marks.length ? [["unsure", "Chưa xác minh với nguồn"]] : [])].map(([c, t]) => h("span", { class: `key ${c}` }, t))),
    edit ? h("div", { class: "filter" }, field("Thêm mức AQL", level), h("p", { class: "buttons" }, button("Thêm mức", () => send("add_levels", level.value, "Đã thêm mức AQL."), { class: "plain" })), v.levels.length ? [field("Bỏ mức AQL", drop), h("p", { class: "buttons" }, button("Bỏ mức", async () => { if (await ask({ title: `Bỏ cả cột AQL ${drop.value} khỏi bản Nháp?`, choices: [["ok", "Bỏ mức"]] })) await send("drop_level", drop.value, "Đã bỏ mức AQL."); }, { class: "plain" }))] : null) : null,
    v.letters.length && v.levels.length ? [h("div", { class: "matrix", tabindex: "0", "aria-label": "Bảng AQL, cuộn ngang để xem hết", onpaste: paste }, h("table", {}, h("thead", {}, h("tr", {}, h("th", {}, "Mã · mẫu"), v.levels.map((a) => h("th", {}, a)))), h("tbody", {}, v.letters.map((l, r) => h("tr", {}, h("th", {}, `${l.letter} · ${l.n}`), v.cells[r].map((x, i) => {
      if (grid[r][i]) grid[r][i].setAttribute("aria-label", `Mã ${l.letter}, AQL ${v.levels[i]}`);
      return h("td", { class: `${cellClass(x)}${bad(l, i) ? " unsure" : ""}`, title: x.error || `Mã ${l.letter}, AQL ${v.levels[i]}: áp dụng mã ${x.use}, ${x.n} mẫu, Ac ${x.ac} / Re ${x.re}` }, grid[r][i] ?? (x.text || "?"));
    })))))), edit ? h("p", {}, button("Lưu Bảng 2", () => send("cells", Object.fromEntries(v.cells.flatMap((cs, r) => cs.map((x, i) => [x.id, grid[r][i].value]))), "Đã lưu Bảng 2."))) : null] : h("p", { class: "help" }, "Chưa có mức AQL.")));
  if (edit) guard(() => root.isConnected && JSON.stringify([letters.map((r) => [r.n.value, r.o.value, r.t.value]), grid.map((r) => r.map((el) => el?.value))]) !== was);
  return root;
}

function lookup(v) {
  const letter = select(v.letters.map((l) => [l.letter, l.letter]), v.letters[0].letter);
  const level = select(v.levels.map((a) => [a, a]), v.levels[0]);
  const out = h("p", { role: "status" });
  let turn = 0;
  const go = async () => {
    const now = ++turn;
    const k = await call(DB01, "qaf_sampling_lookup", { p_id: v.id, p_letter: letter.value, p_aql: level.value }).catch((e) => ({ error: e.message }));
    if (now === turn) out.textContent = k.error || `Mã đã chọn ${k.letter}${k.use_letter !== k.letter ? ` → chuyển sang mã ${k.use_letter} theo bảng nguồn` : ""} · ${k.n} mẫu · Ac ${k.ac} / Re ${k.re}`;
  };
  letter.addEventListener("change", go);
  level.addEventListener("change", go);
  go();
  return h("section", { class: "card" }, h("h2", {}, "Tra thử"), h("div", { class: "filter" }, field("Mã cỡ mẫu", letter), field("Mức AQL", level)), out);
}

function markForm(v, again) {
  const s = sheet([["letter", "Mã cỡ mẫu", pickFrom("— Cả bộ bảng —", v.letters.map((l) => [l.letter, l.letter]), "")], ["aql", "Mức AQL", pickFrom("—", v.levels.map((a) => [a, a]), "")], ["shown_text", "Bảng hiển thị ghi", text("", 20)], ["lookup_text", "Sheet tra ghi", text("", 20)], ["note", "Nội dung *", text("", 500)]]);
  return h("details", {}, h("summary", {}, "Ghi dấu ô xung đột hoặc dữ liệu chưa xác minh"), h("p", { class: "help" }, "Dấu chỉ được thêm, không sửa bảng và không tính lại phiếu cũ. Để trống mã và mức AQL khi nói về cả bộ bảng."), h("div", { class: "fields" }, s.wraps), h("p", { class: "buttons" }, button("Ghi dấu", async () => {
    const r = await s.save((x) => act("qaf_sampling_mark", { id: v.id, ...x }));
    if (r) { await saved("Đã ghi dấu."); await again(); }
  }, { class: "plain" }), s.error));
}

export async function samplingPage(main, id) {
  const v = await call(DB01, "qaf_sampling", { p_id: Number(id) });
  const again = () => samplingPage(main, id);
  const c = v.can;
  const f = v.facts;
  const row = (label, value) => [h("dt", {}, label), h("dd", {}, value || "—")];
  guard(null);
  fill(main, h("p", {}, h("a", { href: "#/sampling" }, "‹ Kế hoạch lấy mẫu")), goneNote("sampling", v.code, v, again),
    h("section", { class: "card" }, h("header", { class: "head" }, h("h1", {}, `${v.label} — ${v.name} `, badge(v.status, v.status_name)), h("div", { class: "buttons" }, c.edit ? link(`#/sampling/${v.id}/edit`, "Sửa thông tin") : null, c.clone ? link(`#/sampling/${v.id}/clone?set=${v.set}`, "Tạo phiên bản mới", "btn small") : null)),
      h("dl", {}, row("Phương thức", v.method === "SM02" ? "SM02 — Lấy mẫu AQL kế hoạch đơn" : "SM01 — Lấy mẫu cố định"), v.two ? row("Chế độ kiểm tra", v.mode) : null, row("Hiệu lực", span(v)), row("Tài liệu nguồn", v.source), v.two ? row("Phiên bản tài liệu nguồn", v.source_version ?? "Chưa ghi") : null, v.handling ? row("Xử lý mẫu không đạt", v.handling) : null, v.note ? row("Ghi chú", v.note) : null, row("Soạn", v.author), v.approver ? row("Kiểm tra, phê duyệt", `${v.approver}, ${time(v.approved_at)}`) : null),
      v.two ? h("p", {}, `${f.letters} mã cỡ mẫu × ${f.levels} mức AQL = ${f.cells} ô, gồm ${f.value} ô Ac/Re, ${f.arrow} ô chuyển mã, ${f.na} ô không áp dụng, ${f.empty} ô thiếu dữ liệu.`) : h("p", { class: "note" }, "Kế hoạch dạng cũ, chỉ để đọc hồ sơ lịch sử: không tạo mới, không sửa và không chọn được cho tiêu chuẩn mới. Phiếu đã lập vẫn đọc và xử lý được."),
      list("Chưa phát hành được:", v.problems, "note bad"), list("Cần xem lại:", v.warnings), v.two ? list("⚠ Dữ liệu chưa xác minh với nguồn chính thức, chỉ dùng cho FAKE:", v.marks.map((m) => `${m.text} (ghi ${time(m.at)}, ${m.user})`)) : list("Bảng còn khoảng trống:", v.gaps), flow(v, "qaf_sampling_action", again), c.mark ? markForm(v, again) : null),
    v.two ? [v.letters.length && v.levels.length ? lookup(v) : null, samplingTables(v, again)] : h("section", { class: "card" }, h("h2", {}, `Bảng cỡ mẫu (${v.entries.length} dòng)`), table(["Mức", "Chế độ", "Cỡ lô", "Mã", "n", "AQL", "Ac", "Re"], v.entries.map((e) => h("tr", {}, [e.level, e.severity, `${e.min ?? "—"} – ${e.max ?? "không giới hạn"}`, e.letter, e.n, e.aql, e.ac, e.re].map((x) => h("td", {}, String(x ?? ""))))))),
    h("section", { class: "card" }, h("h2", {}, "Tiêu chuẩn tham chiếu"), h("p", {}, h("b", {}, "Đang dùng: "), comma(v.left.map((x) => std(...x)), "không có.")), h("p", {}, h("b", {}, "Lịch sử, bản nháp: "), comma(v.used.map((x) => std(...x)), "không có."))), versions(v, smp), history(v.history), removeBox("sampling", v.code, v, "#/sampling"));
}

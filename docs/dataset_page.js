// Trang “Xuất dữ liệu tổng hợp”: chọn phạm vi, xem trước số phiếu và số dòng của cả hai Database, rồi tạo một tệp Excel.
import { DATABASES } from "./config.js";
import { call } from "./router.js";
import { COLUMNS, DATES, GROUPS, ROW_TYPES } from "./columns.js";
import { button, CONCLUSION, dateBox, fail, field, fill, h, isoOf, lines, say, select, STATUS, table } from "./ui.js";

const nice = (n) => n.toLocaleString("vi-VN");
const count = (codes, records) => `${nice(codes)} phiếu${records === codes ? "" : ` (${nice(records)} Revision)`}`;
const both = async (name, args) => {
  const answers = await Promise.allSettled(DATABASES.map((db) => call(db, name, args)));
  const wrong = answers.findIndex((a) => a.status === "rejected");
  if (wrong < 0) return answers.map((a) => a.value);
  const { reason } = answers[wrong];
  if (reason.status !== 0 && reason.status < 500) throw reason;
  throw new Error(`Không đọc được ${DATABASES[wrong].name}. Tệp tổng hợp phải có đủ hai Database nên chưa xuất được. Hãy thử lại sau.`);
};
// Danh mục dùng ở phiếu của Database nào cũng có mặt, không lặp.
const merge = (lists, by = 0) => [...new Map(lists.flat().map((x) => [x[by], x])).values()];

export async function datasetPage(main, query) {
  const choices = await both("qaf_dataset_choices", {});
  const items = (key) => [["", "Tất cả"], ...merge(choices.map((c) => c[key])).sort((a, b) => (a[1] < b[1] ? -1 : 1)).map(([id, code, name]) => [id, key === "factory" ? name : `${code} — ${name}`])];
  const forms = merge(choices.map((c) => c.forms)).sort((a, b) => (a[0] < b[0] ? -1 : 1)), modules = [...new Set(forms.map(([, m]) => m))].sort();
  const text = (name, props = {}) => h("input", { name, value: query.get(name) ?? "", autocomplete: "off", ...props });
  const pick = (name, options, first = "") => select(options, query.get(name) ?? first, { name });
  const history = choices.every((c) => c.history), uses = choices[0].uses;
  const dirty = h("p", { class: "msg", hidden: true }, "Bộ lọc đã thay đổi. Bấm “Xem phạm vi” trước khi xuất.");
  const changed = () => { dirty.hidden = false; if (go) go.disabled = true; };
  const form = h("form", { class: "filter", oninput: changed, onchange: changed, onsubmit: (event) => {
    event.preventDefault();
    const values = [...new FormData(event.target)].filter(([, v]) => v.trim() !== "").map(([k, v]) => [k, k === "from" || k === "to" ? isoOf(v) : v.trim()]);
    if (values.some(([, v]) => v === "")) { say("Ngày không hợp lệ, hãy nhập dd/mm/yyyy (ví dụ 28/12/2026).", true); return; }
    const next = `#/dataset?${new URLSearchParams(values)}`;
    if (next === location.hash) datasetPage(main, query).catch(fail); else location.hash = next; // bấm lại với cùng bộ lọc: đếm lại
  } },
    field("Loại ngày", pick("date_kind", DATES, "received")), field("Từ ngày", dateBox(query.get("from"), { name: "from", oninput: changed })), field("Đến ngày", dateBox(query.get("to"), { name: "to", oninput: changed })),
    field("Nhà máy", pick("factory", items("factory"))), field("Module", pick("module", [["", "Tất cả"], ...modules.map((m) => [m, m === "M02" ? "M02 — Kiểm tra đầu vào (IQC)" : m])])), field("Biểu mẫu", pick("form", [["", "Tất cả"], ...forms.map(([f]) => [f, f])])),
    field("Nhóm đối tượng", pick("group", items("groups"))), field("Đối tượng", pick("object", items("object"))), field("Nhà cung cấp", pick("supplier", items("supplier"))), field("Nhà sản xuất", pick("manufacturer", items("manufacturer"))),
    field("Số lô tự động (6 chữ số)", text("auto_lot", { inputmode: "numeric", maxlength: "6" })), field("Số lô nhà sản xuất", text("mfr_lot")),
    field("Kết luận", pick("conclusion", [["", "Tất cả"], ...Object.entries(CONCLUSION), ["NONE", "Chưa có kết luận"]])), field("Trạng thái", pick("status", [["", "Tất cả, trừ phiếu hủy"], ["ALL", "Tất cả, gồm phiếu hủy"], ...Object.entries(STATUS)])),
    field("Phiên bản phiếu", pick("rev", [["current", "Phiên bản hiện hành"], ...(history ? [["all", "Tất cả phiên bản"]] : [])], "current")), uses.length > 1 ? field("Loại hồ sơ", pick("use", uses, uses[0][0])) : null,
    query.get("lot") ? field("Số lô (tự động hoặc nhà sản xuất)", text("lot")) : null, query.get("q") ? field("Tìm nhanh", text("q")) : null,
    h("p", { class: "buttons" }, h("button", { class: "plain" }, "Xem phạm vi"), h("a", { href: "#/dataset", class: "btn plain" }, "Xóa lọc")));

  const filter = Object.fromEntries([...query].filter(([, v]) => v !== ""));
  let go = null, size = h("div");
  try {
    const sizes = await both("qaf_dataset_size", { p: filter }), { add, LIMIT, tooMany } = await import("./dataset.js");
    const sum = (key) => sizes.reduce((n, s) => n + s[key], 0), rows = add(sizes.map((s) => s.rows)), total = sum("total"), state = add(sizes.map((s) => s.by_status));
    const progress = h("p", { class: "count", role: "status" });
    let stop = false;
    const halt = h("button", { type: "button", class: "plain", hidden: true, onclick: () => { stop = true; halt.disabled = true; } }, "Dừng");
    go = total && total <= LIMIT ? button("Xuất Excel theo phạm vi này", async () => {
      const { makeDataset } = await import("./dataset.js"), { hand } = await import("./export.js"), start = Date.now();
      stop = false; halt.hidden = halt.disabled = false;
      progress.textContent = "Đang kiểm tra phạm vi…";
      try {
        const { name, blob, data } = await makeDataset(filter, sizes[0].environment, sizes[0].use, (step, done, all) => {
          progress.textContent = step === "PACK" ? "Đang đóng gói tệp…" : `${step === "READ" ? "Đang đọc" : "Đang ghi"} ${nice(done)} / ${nice(all)} dòng (${Math.floor((done * 100) / all)}%)`;
          return !stop;
        });
        hand(name, blob);
        progress.textContent = `Đã tạo xong ${name}: ${count(new Set(data.order.map((r) => r.code)).size, data.order.length)}, ${nice(data.total)} dòng, sau ${Math.max(1, Math.round((Date.now() - start) / 1000))} giây.`;
      } catch (error) {
        progress.textContent = "Không tạo được tệp.";
        throw error;
      } finally {
        halt.hidden = true;
        if (!dirty.hidden) setTimeout(() => { go.disabled = true; });
      }
    }) : null;
    size = h("section", { class: "card" }, h("h2", {}, "Phạm vi dự kiến xuất"),
      h("p", {}, h("b", {}, count(sum("codes"), sum("records"))), " · ", h("b", {}, nice(total)), ` dòng dữ liệu · ${COLUMNS.length} cột`),
      h("p", { class: "help" }, sizes.map((s, i) => `${DATABASES[i].name}: ${nice(s.codes)} phiếu, ${nice(s.total)} dòng`).join(" · ")),
      h("p", { class: "help" }, sizes[0].words.map(([k, v]) => `${k}: ${v}`).join(" · ")),
      total ? h("p", { class: "help" }, `Theo trạng thái: ${Object.entries(STATUS).filter(([k]) => state[k]).map(([k, v]) => `${v} ${nice(state[k])}`).join(", ")}.`) : null,
      sum("other") ? h("p", { class: "msg" }, `${nice(sum("other"))} Revision khác cũng khớp bộ lọc nhưng không phải phiên bản hiện hành (bản cũ hoặc bản mở lại đang xử lý).`) : null,
      sum("cancelled") ? h("p", { class: "msg" }, `${nice(sum("cancelled"))} phiếu đã hủy cũng khớp bộ lọc. Chọn trạng thái “Tất cả, gồm phiếu hủy” nếu cần.`) : null,
      total ? null : h("p", { class: "bad" }, "Không có phiếu nào trong phạm vi đã chọn."), total > LIMIT ? h("p", { class: "bad" }, tooMany(total)) : null,
      go ? h("p", { class: "buttons" }, go, halt) : null, dirty, progress,
      table(["Loại dòng", "Số dòng", "Nội dung"], ROW_TYPES.map(([k, about]) => h("tr", {}, h("td", {}, h("b", {}, k)), h("td", {}, nice(rows[k])), h("td", {}, about)))));
  } catch (error) {
    size = h("section", { class: "card" }, lines(error).map((t) => h("p", { class: "bad" }, t)));
  }
  fill(main, h("header", { class: "head" }, h("h1", {}, "Xuất dữ liệu tổng hợp"), h("a", { href: "#/records", class: "btn plain small" }, "‹ Danh sách phiếu")),
    h("p", { class: "help" }, `Một tệp Excel, một trang tính, đủ mọi trường, mọi chỉ tiêu và từng kết quả mẫu của các phiếu trong phạm vi, gộp từ cả hai Database. Bạn không cần chọn trường. Mỗi tệp có tối đa ${nice(1048575)} dòng dữ liệu. Tệp được tạo ngay trên máy bạn, không lưu ở máy chủ.`),
    h("details", { open: !query.size || innerWidth > 900 }, h("summary", {}, "Chọn phạm vi"), form), size,
    h("details", { class: "card" }, h("summary", {}, `Cách đọc tệp và ý nghĩa ${COLUMNS.length} cột`),
      h("p", {}, "Lọc cột “Loại dòng” trước khi cộng hoặc đếm. Số lượng nhận chỉ có ở dòng RECORD, số lượng lô chỉ có ở dòng LOT, số mẫu và Ac/Re chỉ có ở dòng INDICATOR, giá trị đo chỉ có ở dòng SAMPLE. Trong tệp, đưa chuột vào tên cột để xem cùng nội dung này."),
      table(["Nhóm", "Cột", "Ý nghĩa"], COLUMNS.map(([, title, group, , about]) => h("tr", {}, h("td", {}, GROUPS[group][0]), h("td", {}, h("b", {}, title)), h("td", {}, about))))));
}

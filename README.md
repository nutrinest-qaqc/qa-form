# QA-FORM ONLINE

Một trang Web, hai Database Supabase dùng chung (DB01, DB02).

**Giai đoạn hiện tại: D1, kiểm tra điều kiện.** Chỉ có bảng giả, chưa có nghiệp vụ.

| Thư mục | Nội dung |
|---|---|
| `docs/` | Trang Web, chạy bằng GitHub Pages |
| `supabase/migrations/` | Cấu trúc Database, dùng chung cho cả hai project |

## Quy tắc

Kho này công khai. Không đưa vào: mật khẩu, secret key, `service_role`, dữ liệu thật, Master Data, tên nhà cung cấp, hồ sơ nội bộ.
Chỉ khóa **publishable** được ghi trong `docs/config.js`.

## Cài đặt D1

1. Hai project Supabase ở **hai tổ chức riêng**: `QA_WEB_1` là DB01, `QA_WEB_2` là DB02. Bản thử ở Tokyo; bản chính thức tạo lại ở Singapore.
2. Mỗi project: Project Settings → Integrations → GitHub → chọn kho này, Working directory `.`, nhánh `main`, bật **Deploy to production**.
3. DB01: tạo một người dùng thử trong Authentication → Users.
4. DB02: Authentication → Sign In / Providers → Third-Party Auth → Custom OIDC, Issuer URL `https://<mã DB01>.supabase.co/auth/v1`.
5. Ghi địa chỉ và khóa publishable vào `docs/config.js`.
6. Mở trang, đăng nhập, chạy hai lệnh cài đặt trang hiển thị, rồi bấm **Chạy kiểm tra**.

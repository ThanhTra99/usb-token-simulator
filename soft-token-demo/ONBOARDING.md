# ONBOARDING — Môi trường USB Token giả lập (`soft-token-demo`)

> Tài liệu này để **người mới vào team** chạy được môi trường trong ~10 phút và hiểu nó dùng để làm gì.
> Tài liệu tham chiếu đầy đủ nằm ở [`soft-token-demo/README.md`](soft-token-demo/README.md) (đặc biệt là mục **"Hướng dẫn test từ A-Z"**).

> ⚠️ **CHỈ DÙNG ĐỂ TEST.** Đây là token + chứng thư giả lập để test **giao diện / luồng kỹ thuật** ký hợp đồng (tích hợp CMC). **Không** dùng để ký hợp đồng có giá trị pháp lý hoặc gửi lên production của CMC.

---

## 1. Đây là gì và giải quyết vấn đề gì?

Để test luồng "Ký hợp đồng bằng USB Token" trên app, bình thường mỗi QA phải có 1 USB Token vật lý + chứng thư thật → tốn kém, không nhân bản được, không dùng được trong CI.

Project này dùng **SoftHSM2** dựng một **PKCS#11 Token giả lập** ngay trên máy bạn. App sẽ "tưởng" đây là USB Token thật và chạy đúng luồng: **detect token → login PIN → đọc certificate → ký dữ liệu**. Tất cả gói gọn trong thư mục project, không đụng tới keychain/hệ thống.

---

## 2. Cần chuẩn bị gì

- macOS (Apple Silicon hoặc Intel — script tự nhận diện)
- **Homebrew**, **Git**, Terminal (shell mặc định zsh là OK)

---

## 3. Chạy lần đầu (~10 phút)

```bash
git clone <repo-url>
cd soft-token-demo

# Cài 3 package (bỏ qua nếu đã có): softhsm, opensc, openssl@3
brew install softhsm opensc openssl@3

source scripts/env.sh        # ⚠️ phải chạy MỖI khi mở terminal mới
./scripts/doctor.sh          # kiểm tra môi trường — phải [ OK ] hết phần toolchain
./scripts/init-token.sh      # tạo token CMC_TEST + certificate + import
./scripts/verify-token.sh    # xác nhận token & cert đã sẵn sàng
./scripts/test-sign.sh       # ký thử → phải in "PASS"
```

Thấy **`PASS`** ở bước cuối là môi trường đã sẵn sàng. ✅

> 🐢 **Nếu `brew install` bị treo ở "Downloading portable-ruby"** (mạng tải từ ghcr.io chậm): chạy lại với dòng dưới để ép dùng Ruby có sẵn của Homebrew:
> ```bash
> HOMEBREW_RUBY_PATH=/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby \
>   HOMEBREW_NO_AUTO_UPDATE=1 brew install softhsm opensc openssl@3
> ```
> (Máy Intel: đổi `/opt/homebrew` → `/usr/local`.) Nếu báo lỗi `undefined method 'first' for nil` → chạy `brew update` trước rồi cài lại.

---

## 4. 3 giá trị để điền vào app / CMC SDK

Sau khi chạy `doctor.sh` và `verify-token.sh`, copy các giá trị này sang cấu hình app đang test:

| Tham số | Giá trị | Lấy ở đâu |
|---------|---------|-----------|
| **PKCS#11 module** | `…/opt/softhsm/lib/softhsm/libsofthsm2.so` | `doctor.sh` in ra **full path chính xác** (lưu ý: trên macOS là `.so`, không phải `.dll`/`.dylib`) |
| **Token Label** | `CMC_TEST` | cố định |
| **User PIN** | `12345678` | cố định (đổi qua biến `TOKEN_USER_PIN` nếu cần) |
| Slot ID (nếu app bắt buộc) | thường `0` | `verify-token.sh` — **nên dùng Label thay vì Slot** vì số slot đổi sau mỗi lần init |

---

## 5. Quy tắc vàng (nhớ là đỡ mất thời gian)

1. **Mỗi terminal mới → `source scripts/env.sh`** trước khi làm gì. Quên bước này là lỗi #1.
2. **PIN dùng để ký là User PIN `12345678`** — KHÔNG dùng SO PIN (`123456`, chỉ để quản trị token). Nhập sai nhiều lần có thể **khoá token**.
3. **Cần test lại từ trạng thái sạch** → `./scripts/reset-token.sh` (xoá & dựng lại, chỉ trong project).
4. **App GUI mở ngoài terminal** sẽ KHÔNG thấy `SOFTHSM2_CONF` → phải set biến này ở nơi app đọc được, nếu không app báo "no token". Xem mục Troubleshooting trong README.

---

## 6. Khi bị kẹt — tra nhanh

| Triệu chứng | Cách xử lý |
|-------------|-----------|
| App không thấy token nào | Sai đường dẫn module → lấy lại bằng `./scripts/doctor.sh` |
| "no token present" | App chưa đọc `SOFTHSM2_CONF` → set biến cho app, hoặc mở app từ terminal đã `source env.sh` |
| Token rỗng, không có cert | Chạy `./scripts/init-token.sh` rồi `verify-token.sh` |
| Nhập PIN báo sai dù đúng | Dùng đúng **User PIN** `12345678` (không phải SO PIN) |
| `CKR_PIN_LOCKED` (token khoá) | `./scripts/reset-token.sh` để dựng token mới |
| `command not found: softhsm2-util` | Chưa `source scripts/env.sh`, hoặc chưa `brew install softhsm opensc` |

Bảng lỗi đầy đủ + giải thích: **`soft-token-demo/README.md`** → mục Troubleshooting và "Hướng dẫn test từ A-Z" (bước 7).

---

## 7. Bản đồ thư mục / mỗi script làm gì

```
soft-token-demo/
├── scripts/
│   ├── env.sh           # source để nạp môi trường (SOFTHSM2_CONF + PATH)
│   ├── doctor.sh        # chẩn đoán môi trường, in full path module
│   ├── init-token.sh    # tạo token + cert + import
│   ├── verify-token.sh  # xem slot / cert / private key
│   ├── test-sign.sh     # ký thử → PASS/FAIL
│   ├── reset-token.sh   # dựng lại sạch
│   └── common.sh        # thư viện chung (sửa logic ở đây, không sửa lẻ từng script)
├── config/  certs/  tokens/  logs/   # đều tự sinh, KHÔNG commit (xem .gitignore)
└── README.md            # tài liệu đầy đủ + hướng dẫn A-Z
```

---

## 8. Vài điều "đã xử lý sẵn, đừng bất ngờ"

Khi đọc code/log có thể thấy mấy chỗ khác với tài liệu PKCS#11 phổ biến — **script đã tự lo**, bạn chỉ cần biết:

- Module trên macOS Homebrew là **`libsofthsm2.so`** (không phải `.dylib`).
- Private key import dạng **PKCS#8 PEM** (bản SoftHSM 2.7.0 không nhận DER), certificate import bằng `pkcs11-tool`.
- `test-sign.sh` giữ dữ liệu test **ngắn (< 245 byte)** vì cơ chế `RSA-PKCS` ký một lần.

---

## 9. Đọc thêm

- [`soft-token-demo/README.md`](soft-token-demo/README.md) — tài liệu đầy đủ: Architecture, tích hợp PKCS#11, Troubleshooting, FAQ, và **"Hướng dẫn test từ A-Z"** (đọc lại mỗi lần ngồi test).
- [`REQUIREMENT.md`](REQUIREMENT.md) — spec gốc của môi trường.

> Có gì không chạy được, hỏi người dựng môi trường này (xem lịch sử commit / owner repo) trước khi tự sửa `common.sh`.

# soft-token-demo — USB Token giả lập (SoftHSM2) cho test ký hợp đồng điện tử

> ⚠️ **CẢNH BÁO:** Đây là token giả lập **chỉ dùng để test giao diện / luồng tích hợp kỹ thuật**.
> **Không** dùng chứng thư này để ký hợp đồng có giá trị pháp lý hoặc gửi lên môi trường production của CMC.

Môi trường này dựng một **PKCS#11 Token** bằng **SoftHSM2** trên macOS để giả lập USB Token, giúp ứng dụng (tích hợp CMC SDK) có thể: detect token → login bằng PIN → đọc certificate → ký dữ liệu test. Toàn bộ dữ liệu nằm gọn trong thư mục project; không đụng tới keychain hệ thống, Security framework, hay token store mặc định của macOS/SoftHSM.

---

## Mục lục

- [Architecture](#architecture)
- [Project Structure](#project-structure)
- [Installation](#installation)
- [Initialize](#initialize)
- [Verify](#verify)
- [Sign Test](#sign-test)
- [Reset](#reset)
- [Tích hợp với ứng dụng dùng PKCS#11](#tích-hợp-với-ứng-dụng-dùng-pkcs11)
- [👉 Hướng dẫn test từ A-Z](#-hướng-dẫn-test-từ-a-z)  ← *phần đọc lại mỗi lần ngồi test*
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)

---

## Architecture

```
  Ứng dụng / CMC SDK
        │  (PKCS#11 API: C_GetSlotList, C_Login, C_FindObjects, C_Sign …)
        ▼
  libsofthsm2.so           ← module mà app trỏ tới (trên macOS Homebrew là .so)
        │  (đọc đường dẫn token store qua biến SOFTHSM2_CONF)
        ▼
  config/softhsm2.conf  →  directories.tokendir = <project>/tokens
        ▼
  tokens/<serial>/         ← token "CMC_TEST": Private Key + Public Key + Certificate
```

Điểm mấu chốt:

- **`SOFTHSM2_CONF`** trỏ tới `config/softhsm2.conf` của project → mọi thao tác chỉ đọc/ghi trong `tokens/` của project. Tất cả script tự ép biến này, nên không bao giờ chạm token store hệ thống.
- Mọi script địa chỉ token bằng **Label** (`CMC_TEST`), không bằng số slot — vì SoftHSM cấp lại số slot mỗi lần init.
- Ưu tiên **`pkcs11-tool`** (OpenSC) thay cho OpenSSL `engine_pkcs11` để tránh cấu hình engine phức tạp trên macOS mới.
- Không hardcode path: tự phát hiện Apple Silicon / Intel qua `uname -m` và `brew --prefix`.

## Project Structure

```
soft-token-demo/
├── config/        softhsm2.conf (tự sinh — tokendir trỏ vào tokens/)
├── certs/         private.pem · public.pem · certificate.pem (+ .der dùng để import)
├── tokens/        token store của SoftHSM (chỉ chứa token của project)
├── scripts/
│   ├── common.sh        # thư viện chung: log màu, dò path, hàm token/cert
│   ├── env.sh           # `source` để set SOFTHSM2_CONF + PATH
│   ├── doctor.sh        # chẩn đoán môi trường
│   ├── init-token.sh    # tạo token + cert + import
│   ├── verify-token.sh  # xem slot/label/cert/serial/private key
│   ├── test-sign.sh     # ký thử + verify → PASS/FAIL
│   └── reset-token.sh   # xoá & dựng lại sạch (chỉ trong project)
├── logs/          test.txt, test.sig, token-cert.der … (artifact khi test)
├── docs/
└── README.md
```

## Installation

Yêu cầu: macOS (Apple Silicon hoặc Intel), Homebrew, Git.

```bash
# Các package cần thiết (script tự kiểm tra; cài thủ công nếu muốn):
brew install softhsm opensc openssl@3
```

Không cần cài `libp11` trừ khi bạn muốn dùng OpenSSL engine — luồng mặc định dùng `pkcs11-tool` trực tiếp.

> Nếu `brew install` báo lỗi `undefined method 'first' for nil` (cache API hỏng), chạy `brew update` rồi cài lại.

## Initialize

```bash
cd soft-token-demo
source scripts/env.sh        # set SOFTHSM2_CONF, đưa tool vào PATH
./scripts/doctor.sh          # kiểm tra môi trường đủ điều kiện
./scripts/init-token.sh      # tạo token CMC_TEST + cert + import
```

`init-token.sh` sẽ: sinh `softhsm2.conf` → init token (label `CMC_TEST`) → tạo cert RSA-2048 self-signed 10 năm → convert key sang **PKCS#8 PEM** → import key (qua `softhsm2-util`) + cert DER (qua `pkcs11-tool`) vào token → verify. Nếu token đã tồn tại, script hỏi `Reset? (Y/N)`. Đặt `ASSUME_YES=1` để khỏi hỏi (dùng trong automation).

> Ghi chú kỹ thuật: SoftHSM 2.7.0 (bản Homebrew) chỉ nhận **PKCS#8 PEM** cho `--import` (không nhận DER), và module được build dưới dạng `libsofthsm2.so`. Các script đã tự xử lý đúng theo thực tế này.

Giá trị mặc định (đổi được qua biến môi trường):

| Biến | Default | Ý nghĩa |
|------|---------|---------|
| `TOKEN_LABEL` | `CMC_TEST` | Label của token |
| `TOKEN_USER_PIN` | `12345678` | User PIN (app dùng PIN này) |
| `TOKEN_SO_PIN` | `123456` | Security Officer PIN (chỉ để quản trị token) |

## Verify

```bash
./scripts/verify-token.sh
```

Hiển thị: Slot ID, Token Label, danh sách Object (Certificate / Public Key / Private Key), Subject + Serial Number của certificate (đọc trực tiếp **từ token**), và metadata của Private Key. Private key **không bao giờ** được export ra ngoài token.

## Sign Test

```bash
./scripts/test-sign.sh
```

Tạo `logs/test.txt` (ghi rõ là dữ liệu test) → ký bằng `pkcs11-tool --sign --mechanism RSA-PKCS` → verify lại bằng public key → in **PASS** hoặc **FAIL**. Cơ chế RSA-PKCS là PKCS#1 v1.5 thô (ký một lần, dữ liệu phải < 245 byte với khoá 2048-bit nên test data được giữ ngắn), nên bước verify dùng `openssl pkeyutl -verifyrecover` để phục hồi dữ liệu đã ký và so khớp với bản gốc.

## Reset

```bash
./scripts/reset-token.sh
```

Xoá token → dọn sạch `tokens/` của project → sinh lại cert → import lại → verify. **Chỉ tác động trong `tokens/` và `certs/` của project** (có guard chặn mọi đường dẫn khác); tuyệt đối không xoá thư mục SoftHSM hệ thống.

---

## Tích hợp với ứng dụng dùng PKCS#11

Đây là các giá trị cần điền vào cấu hình app / CMC SDK khi test:

| Tham số | Giá trị | Lấy ở đâu |
|---------|---------|-----------|
| **PKCS#11 module** | `/opt/homebrew/opt/softhsm/lib/softhsm/libsofthsm2.so` (Apple Silicon) hoặc `/usr/local/opt/softhsm/lib/softhsm/libsofthsm2.so` (Intel) | `./scripts/doctor.sh` in ra **full path chính xác** trên máy bạn |
| **Token Label** | `CMC_TEST` | biến `TOKEN_LABEL` |
| **Slot ID** | thường `0` (số do SoftHSM cấp, có thể đổi) | `./scripts/verify-token.sh` → dòng *Slot ID* |
| **User PIN** | `12345678` | biến `TOKEN_USER_PIN` |
| **Object ID / Key Label** | `01` / `CMC_TEST` | dùng khi SDK cần chỉ định khoá cụ thể |
| **`SOFTHSM2_CONF`** | `<project>/config/softhsm2.conf` | `env.sh` đã export sẵn |

> ⚠️ Nên cấu hình app bằng **Token Label** thay vì Slot ID khi có thể — số slot do SoftHSM cấp lại sau mỗi lần init.

> ⚠️ Nếu app chạy ngoài terminal đã `source env.sh` (vd. app GUI), nó **sẽ không thấy** biến `SOFTHSM2_CONF`. Khi đó phải cấu hình `SOFTHSM2_CONF` ở chỗ app đọc được (launch script, plist, biến môi trường hệ thống của app…), nếu không SoftHSM sẽ dùng config mặc định và **không thấy token của project**.

---

## 👉 Hướng dẫn test từ A-Z

> Phần này viết theo từng bước thao tác, không chuyên PKI vẫn làm theo được. Đọc lại phần này mỗi lần ngồi test thực tế.

### 1. Setup lần đầu

```bash
git clone <repo-url>
cd soft-token-demo
source scripts/env.sh        # luôn chạy dòng này mỗi khi mở terminal mới
./scripts/doctor.sh          # phải thấy toàn [ OK ] / chỉ còn warning về "chưa init"
./scripts/init-token.sh      # tạo token + cert + import
./scripts/verify-token.sh    # xác nhận token & cert đã sẵn sàng
```

Nếu `doctor.sh` báo thiếu package → chạy `brew install softhsm opensc openssl@3` rồi chạy lại.

### 2. Lấy thông tin cần điền vào app

Chạy 2 lệnh và copy giá trị sang cấu hình app/CMC SDK:

```bash
./scripts/doctor.sh        # lấy FULL PATH của libsofthsm2.so (mục "PKCS#11 module")
./scripts/verify-token.sh  # lấy Slot ID + Token Label
```

| Điền vào app | Giá trị |
|--------------|---------|
| Đường dẫn PKCS#11 module / "Driver" / "Library path" | full path `libsofthsm2.so` từ `doctor.sh` |
| Token / Label | `CMC_TEST` |
| Slot | Slot ID từ `verify-token.sh` (thường `0`) |
| PIN | `12345678` (giá trị `TOKEN_USER_PIN`) |

### 3. Thao tác trên app

1. Mở màn hình tạo hợp đồng → đọc nội dung hợp đồng.
2. Bấm **"Ký hợp đồng"** → chọn phương thức **"USB Token"** (hoặc "PKCS#11 / Smartcard").
3. App gọi PKCS#11 module → xảy ra 1 trong 2 trường hợp:
   - **Detect được:** app hiện danh sách certificate trong token → chọn cert `CN=CMC TEST`.
   - **Không detect được:** xem ngay [bảng lỗi ở mục 7](#7-bảng-lỗi-thường-gặp-khi-app-không-detect-được-token).
4. **Kiểm tra app có gọi đúng module path không:** đối chiếu path trong cấu hình app với path `doctor.sh` in ra. Nếu app có log, tìm dòng nạp module `.so` (hoặc `.dylib`) / `C_Initialize`; bật log SoftHSM bằng cách sửa `log.level = DEBUG` trong `config/softhsm2.conf` rồi xem `logs/` hoặc Console.app.

### 4. Khi app yêu cầu PIN

Nhập đúng **User PIN = `12345678`** (giá trị `TOKEN_USER_PIN`).

Vì sao **không** dùng SO PIN ở bước này? — SO PIN (`123456`) chỉ dùng cho thao tác quản trị token (khởi tạo lại, đặt lại User PIN). Thao tác **ký** cần đăng nhập với tư cách **User**, nên app luôn dùng User PIN. Nhập SO PIN khi app hỏi User PIN sẽ bị từ chối (và tính vào số lần nhập sai → có thể khoá token).

### 5. Sau khi ký xong trên UI

Tự verify lại ở phía mình rằng cơ chế ký vẫn hợp lệ:

```bash
./scripts/test-sign.sh     # phải in ra PASS
```

Nếu app có log ra file chữ ký, có thể xem lại object đã dùng:

```bash
source scripts/env.sh
pkcs11-tool --module "$PKCS11_MODULE" --token-label CMC_TEST \
            --login --pin 12345678 --list-objects
```

### 6. Khi cần test lại từ đầu (clear state)

```bash
./scripts/reset-token.sh   # xoá & dựng lại token sạch (chỉ trong project)
```

Sau đó lặp lại **từ bước 2** (lấy lại Slot ID vì có thể đổi sau khi reset).

### 7. Bảng lỗi thường gặp khi app không detect được token

| Hiện tượng | Nguyên nhân | Cách xử lý |
|-----------|-------------|-----------|
| App không thấy token nào | Sai đường dẫn module `.so` | Lấy lại full path bằng `./scripts/doctor.sh`, dán đúng vào cấu hình app |
| Thấy module nhưng "no token present" | App không đọc được `SOFTHSM2_CONF` (chạy ngoài terminal đã source) | Set `SOFTHSM2_CONF=<project>/config/softhsm2.conf` ở nơi app đọc được; hoặc khởi động app từ terminal đã `source scripts/env.sh` |
| Token rỗng, không có cert | Chưa init hoặc init lỗi | Chạy `./scripts/init-token.sh`, rồi `./scripts/verify-token.sh` |
| Nhập PIN báo sai dù đúng số | SDK yêu cầu định dạng PIN khác / nhầm SO PIN | Dùng đúng **User PIN** `12345678`; kiểm tra SDK có cần PIN dạng chuỗi/không khoảng trắng |
| `CKR_PIN_LOCKED` / token bị khoá | Nhập sai PIN quá số lần cho phép | Chạy `./scripts/reset-token.sh` để dựng lại token mới |
| Sai Slot | App hardcode Slot ID cũ sau khi reset | Lấy lại Slot ID từ `./scripts/verify-token.sh`, hoặc cấu hình app theo **Label** `CMC_TEST` |

---

## Troubleshooting

| Lỗi | Cách xử lý |
|-----|-----------|
| `brew install` → `undefined method 'first' for nil` | `brew update` rồi cài lại (cache API của Homebrew bị hỏng) |
| `softhsm2-util: command not found` | `brew install softhsm`; hoặc `source scripts/env.sh` để thêm vào PATH |
| `ERROR: Could not find the token` | Chưa `source scripts/env.sh` (SOFTHSM2_CONF chưa set) hoặc chưa init token |
| `CKR_PIN_INCORRECT` | Sai User PIN — mặc định `12345678` |
| `CKR_PIN_LOCKED` | Token bị khoá do nhập sai nhiều lần → `./scripts/reset-token.sh` |
| `error: PKCS#11 module ... not found` | Chạy `./scripts/doctor.sh` để lấy path đúng của `libsofthsm2.so` |
| Script báo "Refusing to touch unexpected token directory" | Guard an toàn — `TOKENS_DIR` không trỏ vào `tokens/` của project; kiểm tra bạn đang chạy script từ trong project |

Bật log chi tiết của SoftHSM: sửa `config/softhsm2.conf` → `log.level = DEBUG`.

## FAQ

**Có thể dùng cert này ký hợp đồng thật không?** — Không. Đây là cert self-signed cho mục đích test kỹ thuật, không có giá trị pháp lý và không liên quan tới CA của CMC.

**Có ảnh hưởng tới SoftHSM/keychain hệ thống không?** — Không. Mọi thứ giới hạn trong `config/`, `tokens/`, `certs/` của project. `SOFTHSM2_CONF` ép token store về thư mục project; `reset-token.sh` có guard chặn ghi ra ngoài.

**Vì sao ký bằng `pkcs11-tool` chứ không phải OpenSSL engine?** — Đơn giản, ít lỗi cấu hình `engine_pkcs11` trên macOS mới. Vẫn có thể cài `libp11` nếu app của bạn bắt buộc dùng engine.

**Đổi PIN/Label thế nào?** — Set biến môi trường trước khi chạy script, ví dụ: `TOKEN_USER_PIN=87654321 TOKEN_LABEL=MY_TOKEN ./scripts/init-token.sh`.

**Apple Silicon và Intel khác gì?** — Chỉ khác đường dẫn Homebrew (`/opt/homebrew` vs `/usr/local`). Script tự dò bằng `brew --prefix`, không cần chỉnh tay.

**Mỗi terminal mới có phải làm lại từ đầu?** — Không. Chỉ cần `source scripts/env.sh`. Token và cert đã nằm trong `tokens/`/`certs/` nên giữ nguyên cho tới khi bạn `reset`.

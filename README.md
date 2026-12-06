# FanControl for macOS

Ứng dụng điều khiển quạt và giám sát nhiệt độ tối giản cho macOS (tương tự **Macs Fan Control**), viết hoàn toàn bằng **Swift / SwiftUI / AppKit / IOKit**, hỗ trợ **Apple Silicon (M1–M5)** và **Intel Mac**.

## Tải xuống nhanh

Tải bản phát hành mới nhất tại [GitHub Releases](https://github.com/haphuocsang1801/fan-control/releases/latest) (`FanControl-macOS.zip`), giải nén và kéo `FanControl.app` vào `/Applications`.

## Tính năng chính

- **Giao diện tối giản 1 cột & Menu Bar:**
  - Thanh nhiệt độ tóm tắt trực quan (**CPU Avg**, **CPU Peak**, **GPU**, **Battery**).
  - Hiển thị tốc độ quạt (RPM) và nhiệt độ ngay trên thanh Menu Bar.
- **Các mức tốc độ quạt cụ thể bằng con số:**
  - **Auto (`System`)** · **1 · Êm (`1,500 RPM`)** · **2 · Nhẹ (`2,500 RPM`)** · **3 · Vừa (`3,500 RPM`)** · **4 · Mạnh (`4,500 RPM`)** · **5 · Cao (`5,000 RPM`)** · **6 · Tối đa (`Max RPM`)** · **CPU Curve (`55–85°C`)**.
  - Thanh kéo RPM trực tiếp trên từng quạt + tuỳ chỉnh đường cong cảm biến (Sensor Curve).
- **Tự nâng tốc độ khi nóng (Smart Auto-Boost):**
  - Mức RPM bạn chọn đóng vai trò mức tối thiểu. Khi CPU/GPU vượt ngưỡng (mặc định `85°C`), app tự nâng dần tốc độ quạt để làm mát và tự hạ mượt về mức cũ khi nguội bớt `4°C`.
  - Quạt luôn tự trả về **Auto** khi thoát app, Sleep hoặc crash nhờ watchdog trong `FanControlHelper`.
- **Tự động cập nhật từ GitHub Releases:**
  - Tự kiểm tra bản release mới tại `haphuocsang1801/fan-control`, tải `.zip`, giải nén, thay thế `FanControl.app` và tự khởi động lại chỉ với 1 bấm nút.
- **CLI đi kèm (`fanctl`):** Xem trạng thái, liệt kê cảm biến hoặc chỉnh tốc độ quạt từ Terminal.

## Build từ mã nguồn

```bash
chmod +x Scripts/build-app.sh
./Scripts/build-app.sh --version 1.1.0 --zip
open FanControl.app
```

## Phát hành phiên bản mới (GitHub Release)

Mỗi khi push tag dạng `v*`, GitHub Actions (`.github/workflows/release.yml`) sẽ tự động test, build `FanControl.app`, đóng gói `FanControl-macOS.zip` và tạo GitHub Release để ứng dụng tự phát hiện bản cập nhật mới:

```bash
git tag v1.2.0
git push origin v1.2.0
```

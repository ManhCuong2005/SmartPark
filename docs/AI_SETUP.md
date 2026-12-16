# SmartPark AI — Model nhúng trực tiếp trong dự án (`models/`)

SmartPark tích hợp sẵn **2 file model Deep Learning thật (ONNX)** nằm ngay trong thư mục `models/` của dự án — **chạy ngay 100% cục bộ bằng ONNX Runtime, không cần API key, không cần cài Ollama, không đụng Supabase**:

| File model trong dự án | Dung lượng | Chức năng |
|---|---|---|
| `models/yolov8n.onnx` | ~12.2 MB | Phát hiện & đếm phương tiện (`ô tô`, `xe máy`, `xe tải`, `người`, `vật cản`, `thiết bị`), kiểm tra chồng lấn/sai ô & chống gian lận loại xe (`vehicle_verify`). |
| `models/license_plate_yolo.onnx` | ~11.7 MB | Phát hiện chính xác khung vùng biển số xe trong ảnh. |

## 1. Chạy ngay lập tức (0 cài đặt thêm, 0 API key, 0 Supabase)
Chỉ cần chạy [Run-SmartPark.cmd](../Run-SmartPark.cmd) — hệ thống tự khởi động **AI Server (`http://127.0.0.1:8787`)** nạp sẵn `models/yolov8n.onnx` + `models/license_plate_yolo.onnx`:
- **Staff App (`Báo cáo sự cố → Chụp/Chọn ảnh · AI`):** Chạy suy luận trực tiếp 2 model YOLOv8 ONNX trên ảnh chụp → đếm xe, phát hiện vùng biển số, cảnh báo chồng lấn, tự điền loại sự cố + mô tả + gợi ý xử lý.
- **Admin Web (`✦ Trợ lý AI`):** Phân tích trực tiếp doanh thu, lấp đầy, rủi ro quá tải/no-show, sự cố tồn đọng từ dữ liệu thật.
- **Customer App (`Trợ lý AI tìm bãi thông minh`):** Hiểu yêu cầu tiếng Việt (ô tô/xe máy, mức giá, số giờ đỗ, khoảng cách) và gợi ý thẻ bãi bấm đặt ngay.

## 2. Nâng cấp thêm LLM cục bộ (Tùy chọn — vẫn 0 API key)
Nếu muốn câu trả lời hội thoại tự nhiên hơn và mô tả ảnh sâu hơn nữa bằng LLM chạy trên card GTX 1650 của máy bạn:
```powershell
winget install Ollama.Ollama
ollama pull gemma3:4b
```
AI Server sẽ **tự động phát hiện** Ollama và kết hợp (fuse) kết quả phát hiện từ `models/yolov8n.onnx` + `models/license_plate_yolo.onnx` với `gemma3:4b`!

## 3. Tùy chọn Gemini API / Supabase Edge Function (Production Cloud)
- Điền `GEMINI_API_KEY=...` vào `.env.local` (chạy local) hoặc deploy [supabase/functions/smartpark-ai/index.ts](../supabase/functions/smartpark-ai/index.ts) lên Supabase Cloud.

# Cổng nhân viên

## Cài đặt

1. Kiểm tra dự án Supabase đã có các migration đến 016. Chạy **một lần** [202612180017_staff_gate.sql](../supabase/migrations/202612180017_staff_gate.sql) trong SQL Editor. Không chạy lại các bản trước.
2. Chủ bãi dùng tài khoản hiện tại. Để phân công nhân viên, dùng tài khoản riêng đã đăng ký và xác minh. Không chia sẻ mật khẩu chủ bãi.
3. Người quản trị dự án chạy truy vấn sau trong SQL Editor để tìm bãi.

```sql
select id, name, area from public.parking_lots order by name, area;
```

Thay email và UUID bãi trong câu lệnh sau. Kiểm tra đúng tài khoản và bãi trong kết quả trả về. Không có dòng nào nghĩa là chưa có phân công mới.

```sql
insert into public.gate_staff(user_id, lot_id)
select u.id, l.id
from auth.users u cross join public.parking_lots l
where lower(u.email) = lower('nhanvien@example.com')
  and u.email_confirmed_at is not null
  and l.id = '00000000-0000-0000-0000-000000000000'::uuid
on conflict do nothing
returning user_id, lot_id;
```

Để thu hồi quyền, thay hai UUID bằng đúng cặp ID đã cấp.

```sql
delete from public.gate_staff
where user_id = '00000000-0000-0000-0000-000000000000'::uuid
  and lot_id = '00000000-0000-0000-0000-000000000000'::uuid
returning user_id, lot_id;
```

Quyền nhân viên chỉ áp dụng theo bãi. Tài khoản giữ nguyên vai trò hiện tại. Máy chủ kiểm tra lại quyền mỗi lần tra cứu và xác nhận.

## Vận hành

Khởi động lại `Run-SmartPark.cmd` sau khi cập nhật. Cổng nhân viên nằm ở [localhost cổng 8082](http://127.0.0.1:8082). Khi mở từ thiết bị khác, dùng HTTPS để trình duyệt cho phép camera. Có thể chạy riêng bằng một trong hai lệnh sau.

```powershell
flutter run -d chrome -t lib/main_staff.dart
flutter run --flavor staff -t lib/main_staff.dart
```

- Chọn bãi được phân công. Nếu chỉ có một bãi, ứng dụng mở thẳng camera. Cả hai chiều dùng chung nút **Chụp biển số**.
- Căn một biển số trong khung rồi bấm chụp. Mỗi lần bấm tạo một ảnh tĩnh. Google ML Kit trên Android/iOS hoặc Tesseract.js trên Web đọc chính ảnh đó. Web cần mạng để tải mô hình. Ảnh chỉ dùng trên thiết bị để đối chiếu trong lượt này, không gửi lên Supabase.
- Phóng to ảnh và đối chiếu từng ký tự. Nếu có nhiều kết quả, chọn biển đúng. Nếu ảnh chưa rõ, bấm **Chụp lại** hoặc nhập tay. Chỉ bấm **Xác nhận biển số** khi đã kiểm tra xong để bắt đầu tra cứu. Sửa biển sẽ hủy kết quả tra cứu cũ.
- Ứng dụng kiểm tra lượt gửi trên máy chủ. Xe đang gửi tại bãi sẽ hiện **Kiểm tra xe ra**. Xe chưa có lượt mở sẽ được kiểm tra điều kiện vào. Chỉ thao tác xác nhận thành công mới thay đổi trạng thái, nên có thể chụp lại trước khi xác nhận hoặc dùng máy khác cho lần ra.
- Đối chiếu số với xe thật trước khi xác nhận. Tra cứu không tạo lượt hay thu tiền. Với xe vãng lai, chọn loại xe để áp dụng đơn giá. Máy chủ lưu biển, loại xe, giá tại thời điểm vào, giờ vào và nhân viên trong `public.gate_visits`. Lượt mở chiếm một chỗ cho đến khi xác nhận xe ra. Xe có vé còn hiệu lực ở bãi khác hoặc vé chưa đến giờ sẽ bị chặn để kiểm tra.
- Lúc ra, kiểm tra đúng số tiền rồi xác nhận đã nhận tiền mặt cho xe vãng lai. Phí được làm tròn lên theo giờ, tối thiểu một giờ. Chủ bãi có thể đối soát các cột `cash_amount`, `collected_by` và `checked_out_at` trong `gate_visits`. Khoản này được lưu riêng với báo cáo thanh toán vé đặt trước.
- Vé đặt trước dùng đúng loại xe đã đặt. Vé trả sau trừ ví lúc ra. Vé trả trước chỉ trừ thêm nếu vượt thời gian đã thanh toán. Thiếu số dư, hết chỗ hoặc phí thay đổi sẽ cần xử lý trước khi cho xe qua.
- Chỉ cho xe qua khi máy chủ xác nhận thành công. Nếu mất phản hồi, giữ màn hình mở và bấm **Thử lại cùng lượt** để dùng lại mã giao dịch. Không thu tiền lần hai. Nếu đã đóng ứng dụng giữa giao dịch, đối soát lượt tại máy chủ trước khi thao tác lại.

Máy tự động không người trực vẫn có thể chạy riêng bằng `lib/main_kiosk.dart` với tài khoản chủ bãi. Xem [hướng dẫn kiosk](AUTOMATIC_SCANNING.md).

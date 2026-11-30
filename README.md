# MD05 — SS10 — Bài 04: UFW & Bảo mật cổng Docker published

Repo: `md05_ss10_bai_04` · Chi nhánh: `main` · Tag: `ss10-bai-04`
Tác giả: `ng.trgg.phcc <phuockt04062005@gmail.com>` · GitHub: `ng-trng-phcc`

## 1. Mục tiêu

- Bật UFW trên Ubuntu, đặt chính sách mặc định **deny incoming / allow outgoing**.
- Cho phép SSH (22/tcp) và 8080/tcp; từ chối 8081/tcp với client bên ngoài.
- Chạy hai container Nginx thật, publish 8080 và 8081, chứng minh 8080 truy cập được còn 8081 bị chặn **do tường lửa**, không do ứng dụng.
- Lưu cấu hình có thể tái tạo, lệnh đã chạy và ảnh bằng chứng thật; nộp GitHub kèm Release.

## 2. Hạ tầng kế thừa

VM `rikkei-staging` (QEMU/KVM + libvirt), Ubuntu Server 22.04.5 LTS, hostname
`staging-server`, IP **192.168.122.187/24** — đây là **IP riêng trong mạng NAT**, không phải IP public.
User `ubuntu` (quản trị) và `deploy` (triển khai, có sudo/docker) đều đăng nhập bằng khóa;
root SSH, password auth và keyboard-interactive đã bị vô hiệu ở Bài 03.
Docker Engine 29.10.1 + Compose plugin v5.8.1 đã sẵn; SSH alias `rikkei-staging`, `rikkei-deploy`.

Máy openSUSE đóng vai **client bên ngoài** để kiểm tra kết nối tới VM. Không sửa firewall host,
không sửa rule NAT của libvirt, không expose VM ra Internet.

## 3. UFW — chính sách mặc định

UFW 0.36.1 đã có sẵn (không cần cài). Trước bài: `Status: inactive`.

Lệnh đã chạy (Ubuntu):

```bash
sudo ufw allow 22/tcp
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 8080/tcp
sudo ufw deny 8081/tcp
sudo sed -i 's/DEFAULT_FORWARD_POLICY="DROP"/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw
sudo ufw --force enable
```

Kết quả `ufw status verbose`: `Status: active`, `Default: deny (incoming), allow (outgoing), allow (routed)`;
`22/tcp ALLOW IN`, `8080/tcp ALLOW IN`, `8081/tcp DENY IN` (cả IPv4 và IPv6).
Chỉ các cổng vào được ủy quyền mới được phép. Điều này **không** có nghĩa là mọi giao thức,
mọi luồng outbound hay mọi kết nối established đều bị chặn — outgoing vẫn `allow`.

## 4. Tương tác Docker ↔ UFW

Theo tài liệu chính thức của Docker, traffic đến container được DNAT ở bảng `nat`
trước khi đi qua chuỗi `INPUT`/`OUTPUT` của UFW. Vì vậy `ufw allow 8080/tcp` / `ufw deny 8081/tcp`
**không đủ** để kiểm soát cổng do Docker publish — packet đi vòng qua UFW.

Backend thực tế trên guest: Docker dùng **iptables** (frontend `iptables v1.8.7 (nf_tables)`;
các rule nằm trong `iptables-save`, không phải bảng nftables native của Docker).
Không chuyển backend, không tắt quản lý firewall của Docker, không flush toàn bộ rule.

Giải pháp: chuỗi người dùng `SS10_UFW_DOCKER`, được nhảy tới từ đầu `DOCKER-USER`
(theo khuyến cáo `docs.docker.com/engine/network/firewall-iptables/`):

```text
1. ctstate ESTABLISHED,RELATED                         -> ACCEPT
2. -i enp1s0 -p tcp -m conntrack --ctorigdstport 8080  -> ACCEPT
3. -i enp1s0 -p tcp -m conntrack --ctorigdstport 8081  -> DROP
4. -i enp1s0                                           -> DROP
5. RETURN
```

`ctorigdstport` là bắt buộc: khi tới `DOCKER-USER`, gói đã bị DNAT từ 8080/8081 về cổng 80
của container, nên chỉ khớp `80` thì không phân biệt được hai dịch vụ.
Luồng từ `docker0`, host-local, DNS/image-pull và outbound vẫn bình thường (rule 1 và rule 5).
IPv6: cả hai container publish IPv4 (`0.0.0.0`), guest chỉ có link-local IPv6, không có đường vòng IPv6.

## 5. persistence

| File (trên guest) | Mục đích |
|---|---|
| `/usr/local/sbin/ss10-docker-firewall` | Script idempotent tạo/làm sạch và cài lại chain. |
| `/etc/systemd/system/ss10-docker-firewall.service` | oneshot, `RemainAfterExit=yes`, enabled; chạy lúc boot. |
| `/etc/systemd/system/docker.service.d/ss10-bai-04-firewall.conf` | `ExecStartPost` áp lại rule sau mỗi lần Docker start/restart. |

Bản sanitized của cả ba nằm trong [`firewall/`](firewall/). Script xóa **chỉ** chain/rule của bài này
trước khi cài lại → không tạo rule trùng. Đã kiểm tra sau UFW reload, Docker restart và VM reboot:
số jump `DOCKER-USER → SS10_UFW_DOCKER` luôn là 1, rule 8081 luôn là 1.

## 6. Dự án Nginx

[`nginx-firewall-demo/`](nginx-firewall-demo/) gồm `compose.yaml` và hai trang HTML.
Cả hai dùng cùng image `nginx:stable-alpine`, cùng kiểu publish `0.0.0.0:<host>:80`.
Trên guest project nằm tại `/home/deploy/ss10-bai-04/`, triển khai bằng
`docker compose up -d` dưới user `deploy` (không sudo).

```bash
cd /home/deploy/ss10-bai-04
docker compose config -q
docker compose up -d
docker compose ps
```

## 7. Kết quả kiểm chứng

| Kiểm tra | Kết quả |
|---|---|
| Internal `curl 127.0.0.1:8080` / `:8081` (trong guest) | HTTP 200 / HTTP 200, đúng `<h1>Nginx 8080</h1>` và `<h1>Nginx 8081</h1>` |
| External `curl` từ host → `:8080` | HTTP 200, exit **0** |
| External `curl` từ host → `:8081` | `Connection timed out`, HTTP 000, exit **28** |
| Browser host → `:8080` | Trang Nginx 8080 hiển thị |
| Browser host → `:8081` | `ERR_CONNECTION_TIMED_OUT` / "This site can't be reached" |
| Bộ đếm rule | `ctorigdstport 8080 ACCEPT` nhận packet; `ctorigdstport 8081 DROP` nhận packet → chứng minh firewall gây chặn |
| SSH `rikkei-deploy`, `rikkei-staging` | Vẫn đăng nhập được; root/password vẫn bị từ chối |
| Docker outbound | `DNS_OK`, `OUTBOUND_HTTP_OK` từ container |
| UFW reload | 8080 = 200, 8081 = timeout, rule không trùng |
| Docker restart | Rule được `ExecStartPost` áp lại; compose up lại → kết quả như cũ |
| VM reboot | UFW active, service active/enabled, rule đúng; compose up lại → 8080 = 200, 8081 = timeout |

## 8. Bằng chứng

![UFW status](homework/session_10/exercise_04/ufw_status_verbose.png)

![Port 8080 success](homework/session_10/exercise_04/nginx_8080_access_success.png)

![Port 8081 denied](homework/session_10/exercise_04/nginx_8081_access_denied.png)

![Containers running](homework/session_10/exercise_04/nginx_containers_running.png)

![Docker firewall rules](homework/session_10/exercise_04/docker_firewall_rules.png)

![External CLI test](homework/session_10/exercise_04/external_connectivity_test.png)

Các ảnh được chụp trên workspace 8 trong lúc **cả hai container đang chạy**; sau khi chụp và kiểm tra xong chúng đã được dọn.
Danh sách lệnh thật: [`linux_commands.txt`](homework/session_10/exercise_04/linux_commands.txt)

SHA-256:

```
ec901d425f82ca15f994b54a136e312cf750b53de174d1f9d33bc7221295009e  ufw_status_verbose.png
18815b8f21d6476271ce1f281e5386016f95ee469d6504f90f9774730f6b8e78  nginx_8080_access_success.png
b97b30dd09cd2a742a3d82907d8497501dc824da1792550faaabdf1ced1401a7  nginx_8081_access_denied.png
44c01e0d65182ae8246ca443a942e2883d2f9dee3c194ae2d3035729e17f983b  nginx_containers_running.png
f62e1abb411ffd6b41516eefa5cea62365fa892d9f0809928f1498758b2b0f3f  docker_firewall_rules.png
f73807dc29a12637b2cd6e8518e5497d7df821d527890ce0c1a0812954500bf7  external_connectivity_test.png
```

## 9. Sao lưu & rollback

Backup root-owned trên guest (không commit): `/root/ss10-bai-04-firewall-backup-20261130-040938/`
chứa `default-ufw`, toàn bộ `ufw/`, `iptables-save.txt`, `ip6tables-save.txt`, `nftables.txt`.
Một cơ chế rollback tự động tạm thời đã được giữ sẵn lúc thay đổi; nó đã kích hoạt sớm do hành vi
của môi trường và cấu hình đã được áp dụng lại ngay sau đó, kiểm chứng đầy đủ.

Lệnh gỡ bỏ cấu hình riêng của bài (xem thêm [`firewall/README.md`](firewall/README.md)):

```bash
sudo iptables -D DOCKER-USER -j SS10_UFW_DOCKER 2>/dev/null || true
sudo iptables -F SS10_UFW_DOCKER 2>/dev/null || true
sudo iptables -X SS10_UFW_DOCKER 2>/dev/null || true
sudo rm -f /etc/systemd/system/docker.service.d/ss10-bai-04-firewall.conf \
           /etc/systemd/system/ss10-docker-firewall.service \
           /usr/local/sbin/ss10-docker-firewall
sudo systemctl daemon-reload
sudo ufw --force reset && sudo ufw --force disable
```

## 10. Tái tạo & mở rộng

```bash
# trên host, copy project tới VM
scp -r nginx-firewall-demo/. deploy@192.168.122.187:/home/deploy/ss10-bai-04/
ssh rikkei-deploy 'cd ~/ss10-bai-04 && docker compose up -d'
curl --noproxy '*' http://192.168.122.187:8080/
```

Để ủy quyền cổng mới trong bài sau: `ufw allow <port>/tcp`, thêm rule ACCEPT với
`--ctorigdstport <port>` **trước** dòng `-i enp1s0 -j DROP` trong script, rồi chạy lại script.
Không chỉ dựa vào UFW cho cổng Docker publish.

## 11. Trạng thái cuối

Demo containers đã được `docker compose down` — cổng 8080/8081 đã trống cho bài sau.
UFW, chain `SS10_UFW_DOCKER` và cơ chế persistence vẫn được giữ lại. VM đang chạy,
SSH hardening, user `ubuntu`/`deploy`, Docker Engine/Compose nguyên vẹn. Không cài phần mềm không liên quan.

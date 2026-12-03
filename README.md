# moodle-mssql2pg

Chuyển một database Moodle từ **SQL Server** sang **PostgreSQL** chạy trong Docker,
kèm bước kiểm chứng độc lập và xuất file `.sql` để restore lên server khác.

Tool không gắn với database nào. Mọi thứ — tên container, cổng, volume, thư mục
output — đều suy ra từ **một file config duy nhất**.

```bash
make config          # tao config.yml tu config.example.yml
vi config.yml        # dien ket noi nguon/dich + khoi project:
make all             # build -> test-conn -> migrate -> verify
```

## Cấu hình

Tất cả nằm trong `config.yml` (xem `config.example.yml` để biết đầy đủ chú thích):

```yaml
project:
  name: moodle-pg           # ten container, network, volume
  pg_image: postgres:18
  pg_port: 5433             # cong publish ra host
  output_dir: output
  backup_dir: backup
  tuning:
    max_locks_per_transaction: 512
    max_wal_size: 4GB

source_mssql:
  host: 10.0.0.1
  port: 1433
  db: MOODLE_DB
  user: doc_gia
  password: "..."           # NGUYEN BAN, khong percent-encode
  schema: dbo

target_pgsql:
  host: db                  # ten service trong compose network
  port: 5432
  db: moodle
  user: moodle
  password: "moodle"
  schema: public

options:
  table_prefix: mdl_
  large_table_threshold: 1000000
  exclude_data_tables: []   # de trong = copy day du
```

`make info` in ra cấu hình đang dùng.

### Nhiều database cùng lúc

Mỗi database một file config. Không cần sửa `docker-compose.yml` hay `Makefile`:

```bash
cp config.example.yml config.kho2.yml      # dien thong tin, doi project.name va pg_port
make CFG=config.kho2.yml all
make CFG=config.kho2.yml verify
```

Mỗi project phải có `project.name` và `project.pg_port` khác nhau. Nên đặt
`output_dir` riêng để log và report không đè lên nhau.

> **`project.pg_volume`** mặc định là `<name>_pgdata` và được ghi tuyệt đối —
> compose không thêm tiền tố. Đổi giá trị này trên một project **đang chạy** sẽ làm
> container khởi động với database rỗng (dữ liệu cũ vẫn còn nguyên trong volume cũ,
> không mất). Với project đã có sẵn từ trước, khai báo đúng tên volume đang dùng:
> `docker inspect <container> --format '{{range .Mounts}}{{.Name}}{{end}}'`.

## Các lệnh

| Lệnh | Việc |
|---|---|
| `make info` | Xem cấu hình đang dùng |
| `make build` | Build image migrator |
| `make up` / `down` / `ps` | Bật / tắt / xem container PostgreSQL |
| `make test-conn` | Thử kết nối cả hai đầu |
| `make dry-run` | Sinh file `.load` để xem trước, không nạp dữ liệu |
| `make migrate` | Chạy đầy đủ: discover → migrate → exact → fix → verify |
| `make verify` | **Kiểm chứng độc lập** — đếm chính xác cả hai phía |
| `make report` / `errors` | Tóm tắt report, tìm lỗi trong log pgloader |
| `make psql` | Mở psql vào database đích |
| `make dump` / `dump-verify` | Xuất `.sql` và restore thử để đối chiếu |
| `make test` | Test suite của tool (50 test) |
| `make clean` / `reset` / `destroy` | Dọn output / xoá DB / xoá cả volume |

`reset` và `destroy` hỏi xác nhận; bỏ qua bằng `FORCE=1`.

## Cấu trúc

```
config.yml              cau hinh (KHONG commit)
config.example.yml      mau, co chu thich day du
docker-compose.yml      generic — moi gia tri lay tu .env
scripts/cfg.py          config.yml -> bien cho Makefile, compose va script shell
scripts/lib.sh          load_cfg() cho cac script shell
Makefile                cac lenh o tren
moodle-mssql2pg/        tool python: discover -> generate -> migrate -> fix -> verify
verify_deep.sh          kiem chung doc lap 7 muc
check_moodle_schema.sh  chay check_database_schema.php cua Moodle len DB dich
fix_moodle_indexes.sh   (tuy chon) tao cac index Moodle mong doi nhung nguon khong co
run_moodle_test.sh      dung mot Moodle that tro vao DB da migrate
```

`.env` và `.cache/` do Makefile sinh ra từ config — chứa mật khẩu, đã gitignore.

## Kiểm chứng

`make migrate` kết thúc bằng report riêng của tool, nhưng **đừng dừng ở đó**.
Report lấy số dòng nguồn từ `sys.partitions` (ước lượng, chụp lúc bắt đầu chạy) —
database nguồn đang chạy thật thì các bảng ghi liên tục luôn bị báo lệch dù bản sao đúng.

`make verify` đếm chính xác `COUNT(*)` cả hai phía và so 7 mục:

1. Tổng số bảng — **đếm tất cả, không lọc theo `table_prefix`** (xem cạm bẫy 1)
2. `COUNT(*)` chính xác các bảng report báo lệch
3. Toàn vẹn tiếng Việt (ký tự U+FFFD, số bản ghi có dấu)
4. Index / primary key / foreign key / cột boolean hai phía
5. Sequence — `max(id)` phải nhỏ hơn `last_value`
6. **Từng cột một**: tên, kiểu, độ dài, NOT NULL; 6b DEFAULT; 6c độ dài lớn nhất của
   mỗi cột text (lộ nội dung bị cắt)
7. Kích thước DB đích

Kiểm chứng có thẩm quyền hơn nữa — để chính Moodle đối chiếu schema với định nghĩa
XMLDB của nó:

```bash
./check_moodle_schema.sh /duong/dan/toi/source-moodle
MDLTEST_SRC=/duong/dan/source MDLTEST_DATA=/duong/dan/moodledata ./run_moodle_test.sh
```

## Ba cạm bẫy đã gặp thật

### 1. `table_prefix` bỏ sót bảng trong im lặng

Bước discover chỉ lấy bảng có tiền tố `options.table_prefix`. Bảng không mang tiền
tố đó bị bỏ qua **và `report.md` vẫn báo PASS**, vì report chỉ đối chiếu những bảng
đã discover. Một database thật có 704 bảng, 2 bảng (`khdt`, `lop`) không có tiền tố
`mdl_` → chuyển thiếu mà không có cảnh báo nào.

`make verify` mục 1 giờ đếm **tất cả** bảng ở nguồn và liệt kê bảng chỉ có ở một
phía. Nạp bù bằng một file `.load` riêng, rồi tự chạy lại `ALTER COLUMN ... TYPE
varchar(n)` cho các cột của chúng — bước `fix` đã chạy xong trước đó nên không tự xử lý.

### 2. Mật khẩu phải test qua pgloader thật, không phải qua `sqlcmd`

pgloader gửi nguyên văn URI, `sqlcmd` thì không. Kết nối được bằng `sqlcmd` **không**
chứng minh pgloader kết nối được. Trước khi chạy một migration nhiều giờ, thử một
bảng nhỏ:

```bash
make dry-run
sed "s/^INCLUDING ONLY.*$/INCLUDING ONLY TABLE NAMES LIKE 'mdl_book' IN SCHEMA 'dbo';/" \
    output/batch_1.load > output/_probe.load
docker compose run --rm --no-deps -e TDSPORT=<port> \
    --entrypoint pgloader migrator /app/output/_probe.load
```

### 3. `psql -c A -c B` là MỘT transaction

Nhiều `-c` chạy chung một transaction: một lệnh lỗi thì **tất cả rollback**, kể cả
những lệnh đã in ra `ALTER TABLE`. Gặp khi ghép `ALTER` với `VACUUM` (VACUUM không
chạy được trong transaction). Tách riêng từng lệnh, rồi kiểm tra lại kết quả.

## Ba lỗi pgloader làm hỏng schema (Moodle không chạy được)

pgloader **bỏ typemod** khi tạo bảng, và PostgreSQL **cắt tên identifier ở 63 ký tự**.
Cả ba hậu quả dưới đây đều được vá trong bước `fix` của tool.

1. **`nvarchar(100)` → `text`**. Moodle đọc metadata cột: `text` → meta_type `X`
   (clob), và `moodle_database->where_clause()` từ chối **mọi** điều kiện so sánh
   bằng trên cột đó. Site chết ngay khi khởi động:

   ```
   Comparisons of text column conditions are not allowed.
   Please use sql_compare_text() in your query.
   Error code: textconditionsnotallowed
     line 204 of /lib/classes/plugin_manager.php: call to moodle_database->get_records()
   ```

   → `fix` chạy `ALTER COLUMN ... TYPE varchar(n)` theo đúng độ dài bên MSSQL.

2. **`decimal(10,5)` → `numeric` không precision**, gồm các cột điểm như
   `mdl_grade_grades.finalgrade`. Moodle báo `size is (-1,65531), expected (10,5)`.
   → cùng cơ chế, `ALTER COLUMN ... TYPE numeric(p,s)`.

3. **Mất UNIQUE index.** pgloader đặt tên `idx_<oid>_<tên-gốc>`; hai index dài giống
   nhau ở đầu bị PostgreSQL cắt còn 63 ký tự thành **trùng tên** → lỗi
   `42P07 relation already exists`, chỉ tạo được một, mất ràng buộc unique.
   → `fix` đối chiếu index hai phía theo `(bảng, cột, unique)` — không theo tên vì
   pgloader đổi tên — rồi tạo bù với tên rút gọn kèm hậu tố băm.

## Năm lỗi pgloader làm sai dữ liệu mà số dòng vẫn khớp

Tìm ra khi chạy một bảng thử chứa giá trị biên của mọi kiểu (giá trị lớn nhất, nhỏ
nhất, NUL, emoji, chuỗi dài 2 triệu ký tự...). Report đếm dòng không thấy lỗi nào
trong số này, nên `make verify` có thêm mục 6b (DEFAULT) và 6c (độ dài text).

| Kiểu nguồn | Lỗi khi chưa sửa | Cách tool sửa |
|---|---|---|
| `nvarchar(max)`, `ntext`, `varbinary(max)` | Chỉ chép **2048 ký tự đầu** (4096 byte, giới hạn mặc định của FreeTDS): bài giảng, câu hỏi, bài đăng dài bị cắt | `text size = 2147483647` trong `freetds.conf` (Dockerfile); `run` dừng ngay nếu máy thiếu dòng này |
| `decimal`, `numeric`, `money` | Driver đọc qua float đơn, giữ khoảng 7 chữ số: `1234.56789` → `1234.5679`, `99999.99999` → `100000` (và `ALTER ... numeric(10,5)` sau đó báo tràn số) | Bước `exact`: đọc lại các cột này từ MSSQL dưới dạng chuỗi, `UPDATE` theo `id` những dòng lệch |
| `tinyint` | Đọc có dấu: `255` → `-1` | Bước `exact` như trên |
| Chuỗi chứa ký tự NUL (`0x00`) | PostgreSQL từ chối, pgloader **bỏ cả lô COPY**: mất dữ liệu cả bảng | `CAST ... using remove-null-characters` (bỏ ký tự NUL) |
| `uniqueidentifier` | Ghi thành mảng byte `#(143 73 ...)` | `using sql-server-uniqueidentifier-to-uuid` |

Chép đủ text dài thì mỗi lô dòng nặng hơn nhiều (pgloader giữ chuỗi 4 byte/ký tự). Với
mặc định 100.000 dòng/lô và heap 1 GB, bảng như `mdl_notifications` làm pgloader **hết
heap và treo** ở trình gỡ lỗi `ldb`. Tool giờ dùng lô nhỏ (`prefetch_rows: 5000`,
`batch_rows: 2000`), heap `pgloader_heap_mb: 4096`, và báo lỗi ngay thay vì treo.

Chưa sửa được: `decimal(p,0)` với giá trị vượt 64 bit (vd `decimal(20,0)` =
`99999999999999999999`) làm pgloader bỏ cả bảng; Moodle không có kiểu cột này, bảng
riêng nào có thì report sẽ báo lệch số dòng.

Thêm hai chỗ PostgreSQL khác MSSQL mà `fix` bù cho giống bản cài thẳng trên PostgreSQL:
index `mdl_cont_pat_ix_pattern` (`path varchar_pattern_ops`, Moodle chỉ tạo trên
PostgreSQL) và không gắn sequence cho `mdl_context_temp`.

## Ba lỗi môi trường đã phải sửa để chạy được

1. **Base image không dùng được.** `dimitri/pgloader:latest` là Debian 11 (Python 3.9)
   trong khi tool yêu cầu Python ≥ 3.10, và apt keyring của nó đã hỏng.
   → `moodle-mssql2pg/Dockerfile` build từ `debian:bookworm-slim`: Python 3.11 +
   pgloader 3.6.7~devel (đúng version pgloader mà image gốc đóng gói).

2. **Tool percent-encode mật khẩu, pgloader thì không decode.** pgloader gửi thẳng
   chuỗi trong connection string tới server, nên `%23` đến server vẫn là `%23`.
   → `config.py` giữ nguyên bản và báo lỗi ngay nếu mật khẩu chứa `@` hoặc `/` —
   pgloader không có cách nào biểu diễn hai ký tự này.

3. **FreeTDS mặc định client charset ISO-8859-1.** Nguồn collation
   `SQL_Latin1_General_CP1_CI_AS` (CP1252) với hàng nghìn cột `nvarchar` tiếng Việt:
   để mặc định thì pgloader chết với `INVALID-UTF8-CONTINUATION-BYTE`, không chết thì
   tiếng Việt cũng hỏng.
   → Dockerfile ép `client charset = UTF-8` và `tds version = 7.4` (và `text size`,
   xem bảng ở trên). Chạy không dùng Docker thì phải sửa `freetds.conf` như vậy.

## Xuất file .sql

```bash
make dump          # sinh .sql + ban tuong thich + ban .gz
make dump-verify   # restore lai vao DB tam de doi chieu so dong, roi xoa
```

Hai bản, dữ liệu giống hệt, chỉ khác vài dòng đầu file:

| Server đích | File |
|---|---|
| PostgreSQL 18 trở lên | `<db>.sql` |
| PostgreSQL 13 → 17 | `<db>-pg13-17.sql` |

Bản `pg13-17` bỏ `\restrict`/`\unrestrict` (lệnh của `psql` mới) và
`SET transaction_timeout` (tham số chỉ có từ PostgreSQL 17) — hai thứ làm server cũ
báo lỗi ngay dòng đầu.

Nén bằng `pigz` nếu máy có (dump nhiều GB nhanh hơn `gzip` hàng chục lần), tự lùi về
`gzip` nếu không.

Các bước restore chi tiết: **[RESTORE.md](RESTORE.md)**.

## Lưu ý khi đọc `report.md`

Report của tool so **ước lượng nguồn** với **đếm chính xác đích**, và chỉ xét những
bảng bước discover tìm được. Nó hữu ích để soi nhanh, nhưng `make verify` mới là
căn cứ để kết luận.

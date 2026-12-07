# disql 参考手册（达梦 DM8）

> 所有条目都在 [`scripts/dm.sh`](../scripts/dm.sh) 或等价 `disql` / `docker exec` 命令下实测过（DM8 8.1.3.x / 8.1.4.x）。
> 标 ✗ 的是"实测环境不支持"，不要当成通用结论套到别的 DM 版本；不同构建的字典视图与选项可能不同。

## 1. 调用形态

| 形态 | 命令 | 退出码 |
|---|---|---|
| 一次性 SQL | `disql -S USER/"PWD"@HOST:5236 -E "select 1 from dual;"` | 真实（0 成功 / 1 有错） |
| 执行脚本文件 | `disql -S USER/"PWD"@HOST:5236 \`file.sql` | **恒 0，必须自己扫错误输出** |
| 标准输入 | `disql -S USER/"PWD"@HOST:5236 < file.sql` | 恒 0 |
| 免登录进会话 | `disql -S /nolog` 然后 `CONN USER/"PWD"@HOST:5236` | 交互 |
| 交互式 | `disql USER/"PWD"@HOST:5236` | 交互 |

- `<start>` 三种写法：`` `file ``（反引号）、`@file`、`START file`；`@@file` 只能在已进入 disql 后用。
- 参数以空格传给 `docker exec` 时**不要经过 `bash -c`**：直接用
  `docker exec -i <ctr> env LANG=en_US.UTF-8 LD_LIBRARY_PATH=/opt/dmdbms/bin /opt/dmdbms/bin/disql ...`
  可完全绕开 shell 吃引号的问题（`dm.sh` 就是这么做的）。
- **不写登录串的回退方案**（引号死活传不进去时最稳）：`disql -S` 不带任何参数，
  用 stdin 前两行喂账号、密码（实测可用）：

  ```bash
  docker exec -i <容器名> env LANG=en_US.UTF-8 LD_LIBRARY_PATH=/opt/dmdbms/bin \
    /opt/dmdbms/bin/disql -S <<'EOF'
  APP_USER
  P@ss#1
  select user from dual;
  exit
  EOF
  ```

- 自检引号是否传到位：报错文本里出现 `servername is 123456@127.0.0.1` 这类
  "密码后半段 + 主机" 的拼接，就说明 disql 只收到了第一个 `@` 之前的内容。

## 2. 命令行选项

| 选项 | 含义 |
|---|---|
| `-S` | 静默：不打印 banner/版本行 |
| `-L` | 登录只尝试一次（默认失败重试 3 次才退出，脚本里会白等） |
| `-E "<SQL>[; <SQL>]"` | 直接执行 SQL；**这是退出码唯一可靠的模式** |
| `-C "<set|column 命令>"` | 登录前施加 disql 设置，如 `-C "set heading off"`（可重复） |
| `-h` / `help` | 帮助 |
| `/nolog` | 不连接直接进会话 |
| 登录串 | `USER/PWD@HOST:PORT`；**PWD 含 `@`、`#` 等必须写成 `USER/"PWD"@HOST:PORT`** |

`-C` 实测有效的：`set heading off`、`column ...`。
`-C` 实测**无效**的：`set autocommit on`（登录后被重置，必须写在会话脚本里，见 §4）。
选项大小写以 `disql -h` 为准：不同构建有的同时接受 `-e/-E`、`-c/-C`，有的只列 `-E/-C`。
本仓统一用 `-E`（两者都认）。

## 3. 常用元命令（会话内，非 SQL）

| 命令 | 用途 |
|---|---|
| `CONN USER/"PWD"@HOST:PORT` | 登录/切换连接 |
| `DESC <表名>` / `DESCRIBE` | 列定义（列名/类型/是否可空），等价 `USER_TAB_COLUMNS` 查询 |
| `SET HEADING OFF` / `SET PAGESIZE 0` | 去表头 / 去分页空行（适合喂给脚本解析） |
| `SHOW AUTOCOMMIT` | 查看提交模式（缺省 `AUTOCOMMIT OFF`） |
| `SPOOL /tmp/out.txt` … `SPOOL OFF` | 把结果输出到文件（要"纯值"文件必须先去表格装饰，见下） |
| `HOST <shell 命令>` | 不退出 disql 执行 shell |
| `START file.sql` / `@file.sql` | 执行脚本 |
| `HELP [topic]` | 命令帮助；某些版本 `HELP INDEX` 报 `DISQL-10005`（不存在） |
| `EXIT` | 退出。**正常退出会提交未提交事务**（见 §4） |

### 3.1 导出"纯值"文本（喂脚本/对账用）

默认 `SPOOL` 会把行号列、表头、`used time: ...` 尾巴一起写进文件。实测要拿到只含值的文件：

```sql
set pagesize 0
set heading off
set feedback off
set timing off
set lineshow off
set trimspool on
spool /tmp/out.txt
select count(*) from sys_user;
spool off
```

实测产物：`od -c /tmp/out.txt` → `0000000   3  \n` / `0000002`（严格两字节）。
容器内文件用 `docker cp <容器名>:/tmp/out.txt ./` 取到宿主机。

## 4. 事务语义（实测结论，容易踩）

| 场景 | 结果 |
|---|---|
| 默认模式 | `AUTOCOMMIT OFF`（会话内不自动提交） |
| `-E "insert ...;"` 不写 commit，进程正常退出 | **数据可见** —— 正常 EXIT 会提交 |
| 会话内 `insert ...; rollback;` | 回滚生效 |
| 脚本里 `set autocommit on` 后 `insert ...; rollback;` | 提交立即生效，rollback 无效 |
| `-C "set autocommit on"` | **不生效**（登录时被重置） |

→ 自动化写入要么显式 `commit;` 收尾，要么脚本第一行 `set autocommit on`；
`dm.sh -f` 走脚本模式时请把 `set autocommit on` 写在文件里，不要指望 `-C`。

## 5. 字典 / 视图速查（全部实测可查）

```sql
-- 当前用户（schema）与表清单
select user from dual;
select table_name from user_tables where table_name like 'APP%';
-- LIKE 里 _ 是通配符：要精确匹配"app_ 前缀"用转义
select count(*) from user_tables where table_name like 'APP#_%' escape '#';
select column_name, data_type, data_length, nullable
  from user_tab_columns where table_name = 'SYS_USER';
select index_name, table_name, uniqueness from user_indexes;
select constraint_name, constraint_type, table_name from user_constraints;

-- 建表 DDL（两种都可用）
call sp_tabledef('APP_SCHEMA', 'SYS_USER');
select dbms_metadata.get_ddl('TABLE','SYS_USER','APP_SCHEMA') from dual;

-- 实例参数与兼容性核验
select sf_get_case_sensitive_flag();                      -- 期望 0（大小写不敏感）
select para_name, para_value from v$dm_ini
  where para_name in ('LENGTH_IN_CHAR','COMPATIBLE_MODE');   -- 常见期望 1 / 4(MySQL)
-- 参数含义别猜：v$dm_ini 自带 description，DM 官方口径就在里面
--   COMPATIBLE_MODE: 0:none,1:SQL92,2:Oracle,3:MS SQL Server,4:MySQL,5:DM6,6:Teradata,7:PG,8:DB2
--   LENGTH_IN_CHAR:  0: in BYTE, 1: in CHAR
select para_name, para_value, default_value, description from v$dm_ini
  where para_name in ('LENGTH_IN_CHAR','COMPATIBLE_MODE');
-- 注意：v$dm_ini 里没有名为 CASE_SENSITIVE 的参数，大小写行为看
-- GLOBAL_STR_CASE_SENSITIVE=0；表名实际以小写存储，sys_user / SYS_USER 均可解析。
select para_name, para_value from v$dm_ini where para_name = 'GLOBAL_STR_CASE_SENSITIVE';

-- 会话、锁、等待
select sess_id, user_name, state, substr(sql_text,1,60) from v$sessions;
select * from v$lock;
select * from v$trxwait;
select name, status$, mode$ from v$instance;
select banner from v$version;

-- 执行计划
explain select count(*) from sys_user;
```

## 6. 常见错误码（实测样本）

| 报错 | 含义 / 处置 |
|---|---|
| `[-2007] Syntax error` | 语法/保留字/不支持的对象名。例：`SHOW TABLES` 不支持（改用 `USER_TABLES`）；`domain` 是保留字需 `EXCLUDE_RESERVED_WORDS` |
| `[-2104] Invalid table name` / `[-2106] Invalid table or view name` | 表不存在（大小写不敏感模式下 `user_tables` 里查到的名字才是准的） |
| `[-2207] Member access [xxx] unresolved` | 函数不存在，例 `GROUP_CONCAT`（换 `LISTAGG(...) WITHIN GROUP(ORDER BY ...)`） |
| `[-4015] Invalid select item` | 该函数不能出现在 select 列表（例 `sp_tabledef` 要用 `call`） |
| `[-2501] Invalid username or password` | 账号/密码错误；密码含特殊字符时**先怀疑引号没传到位** |
| `[-6169] Column out of length` | 值超出列长（`LENGTH_IN_CHAR=0` 字节语义时，中文按 3 字节算） |
| `comm_inet_server_connect_port ... [-70028] Create SOCKET connection failure` | 解析登录串失败，典型原因：密码里的 `@` 没被双引号包住 → 把 `P@ss#1@host` 当成主机名 |
| `DISQL-10036 connection lost` / `DISQL-10029 Can not connect to SERVER after three tries` | 连不上（容器没起、端口不对、账号错）。脚本里加 `-L` 避免重试三次 |
| `DISQL-10005 Can not find help of this item` | `HELP` 主题不存在 |
| 中文脚本"吞掉"收尾引号 → `[-2048]/[-2007]` | locale 为 `POSIX` 时 disql 按 GBK 解码 UTF-8 脚本；固定 `LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8` |

## 7. MySQL → DM 方言速查（`COMPATIBLE_MODE=4` 实测）

| MySQL 写法 | 实测结果 |
|---|---|
| `LIMIT 10` | ✓ 可用 |
| `IFNULL(a,b)` | ✓ 可用 |
| `GROUP_CONCAT(x)` | ✗ `[-2207]` → 用 `LISTAGG(x,',') WITHIN GROUP(ORDER BY x)` |
| `SHOW TABLES` | ✗ `[-2007]` → `SELECT TABLE_NAME FROM USER_TABLES` |
| `` `backtick` `` 标识符 | ✗ → 用双引号 `"col"` 或不加引号 |
| `DROP TABLE IF EXISTS t` | ✓ 可用（单独一条语句时） |
| 列长度 `varchar(N)` | ⚠️ 不等价：`LENGTH_IN_CHAR=1` 时按 **4N 字节**卡上限（N=30 可存 40 个汉字），MySQL 是**严格 N 字符**（30 个汉字就报错）；`LENGTH_IN_CHAR=0` 时 N 只等于 N 字节 |
| MySQL 行内 `COMMENT 'xx'` | ✓ 兼容模式可解析（转换脚本按此生成） |
| 多语句 DDL+DML 塞进同一个 `-E` | 实测出现过 `[-2104]` 误报 → **DDL 一条一个调用** |
| `JSON` 类型 | ⚠️ DM8 对 JSON 支持有限，长文本常用 `CLOB` 存储 |

## 8. 实例差异与参数（跨环境注意）

| 项 | 说明 |
|---|---|
| 实例参数一票否决 | `COMPATIBLE_MODE=4`（MySQL 兼容）、`LENGTH_IN_CHAR`、UTF-8、大小写不敏感（`GLOBAL_STR_CASE_SENSITIVE=0`）这些在建库时定，改不了；换环境前先核对 |
| ⚠️ 长度语义（实测） | `LENGTH_IN_CHAR=1` 时 `data_length` 报**字符数**（`varchar(30)`→30），但 DM 按 4 字节/字符预留、只卡字节上限：`varchar(30)` 实测存得下 **40 个汉字**（120 字节），第 41 个才 `[-6169]`。**MySQL 是严格 N 字符**，两者不等价（达梦更宽），本地长度结论不能外推到 MySQL |
| ⚠️ `LENGTH_IN_CHAR` 与版本 | 新版 DM8 构建可能**不再允许**把 `LENGTH_IN_CHAR` 设为 1（报 `-836`），只能在 dminit 建库时定；该参数建成后不可改 |
| ⚠️ license | 试用/开发版 license 有到期日（`V$LICENSE.expired_date`），到期后实例起不来；生产/长期环境请用正式 `dm.key` |
| 容器镜像 | 社区 DM8 镜像（如 `hanyf/damengdb`）通常只带服务端与 disql，不含 JDBC 驱动；容器内 disql 常见于 `/home/dmdba/dmdbms/bin` 或 `/opt/dmdbms/bin` |
| 版本差异 | 字典视图列名、`v$` 视图、`-e/-E` 选项在不同构建上有差异；脚本里应只依赖 `-E`，查询前先核对 `user_tab_columns` |
| 生产库 | 本仓不内置任何生产连接信息；连接串必须显式传参，写操作前必须人工确认 |

## 9. 操作风险清单

- **写操作**：`disql` 正常退出即提交（§4），`-E` 跑 `update/delete` 前先用同条件 `select count(*)` 确认影响面。
- **生产库**：不写默认连接；对生产执行 `update/delete/drop/truncate` 前必须让用户确认。
- **DDL**：`drop`/`truncate` 前先 `select table_name from user_tables where table_name='X'` 确认对象存在且名字正确。
- **导出/备份**不要用 disql 拉全表：逻辑导出用 `dexp` / 导入 `dimp`，快速装载 `dmfldr`，物理备份 `dmrman`。
- **大结果集**：交互模式加 `-S`，并把输出重定向/`spool` 到文件，避免污染上下文。

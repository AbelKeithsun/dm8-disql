---
name: dm8-disql
description: 当需要用命令行操作达梦 DM8 数据库时使用——连库查询、看表结构与建表 DDL、查实例参数与锁会话、跑 SQL 脚本、批量改数据，或在 MySQL 与达梦之间对比方言、排查达梦报错码（-2007/-2106/-2501/-70028/DISQL-10036）时。适用于本机已装 disql（Linux DM 客户端）或把 disql 放在 Docker 容器里、需要脚本化/自动化调用 disql 的场景。触发词：disql、达梦命令行客户端、DM8 跑脚本、disql 退出码、dm.sh。
---

# 达梦 DM8 命令行操作（disql）

> 独立开源项目：<https://github.com/AbelKeithsun/dm8-disql>。安装、连接方式、故障排查见仓库 [README](README.md)。
> 姊妹项目：<https://github.com/AbelKeithsun/dm8-dmq>（没有 disql 的机器用 JDBC 客户端 `dmq`）。

达梦自带的命令行客户端是 **disql**（DIsql），是 `mysql` / `psql` 的对等物，不是 MySQL 语法糖。
disql 只随达梦服务端/客户端发行，**没有 macOS 官方构建**；在 macOS 上要么在容器里用它，要么改用姊妹项目 `dmq`。

本仓的 `scripts/dm.sh` 是一层**不做 SQL 改写**的包装，只解决 disql 自身最容易踩的四个问题：
密码引号、locale、`LD_LIBRARY_PATH`、脚本模式退出码恒 0。

## 安装

```bash
git clone https://github.com/AbelKeithsun/dm8-disql.git
cd dm8-disql
scripts/install.sh                 # 软链到 ~/.local/bin/dm-disql
dm-disql -h                        # 看到用法即成功
```

`install.sh` 只建符号链接；命令名默认 `dm-disql`，可自定义：
`scripts/install.sh ~/.local/bin dm`。

## 首选入口：`scripts/dm.sh`

```bash
S=scripts/dm.sh

export DM_USER=APP_USER DM_PASSWORD='P@ss#1' DM_DSN=db.example.com:5236

$S -e "select count(*) as n from sys_user;"          # 一次性 SQL，退出码真实（0/1）
$S -f script.sql                                     # 跑脚本，出错返回 1
$S -C "set heading off" -e "select 1 from dual;"     # 附加 disql 设置
$S                                                   # 交互式
echo "select 1 from dual;" | $S                      # 标准输入
$S -d db.example.com:5236 -u USER -p 'PWD' -e "select 1 from dual;"   # 临时连别的实例
```

连接参数：

| 参数 | 环境变量 | 说明 |
|---|---|---|
| `-u USER` | `DM_USER` | 用户名（**必填**） |
| `-p PWD` | `DM_PASSWORD` | 密码（**必填**，脚本会自动加双引号） |
| `-d HOST:PORT` | `DM_DSN` | 服务端地址，默认 `localhost:5236` |
| `-c CONTAINER` | `DM_CONTAINER` | 容器名；设置且容器在跑时走 `docker exec` |
| — | `DM_MODE` | `local` / `container`，强制指定执行位置 |
| — | `DM_DISQL` | disql 路径；留空自动探测 `PATH` 与常见安装目录 |
| — | `DM_LOCALE` | 默认 `en_US.UTF-8`，不要改成 POSIX |

**本仓不再内置任何默认账号/容器名**：必须显式提供连接信息，避免误连。
容器模式示例：`DM_CONTAINER=my-dm8 dm-disql -e "select 1 from dual;"`（此时 `DM_DSN` 用容器网络内可达的地址，如 `localhost:5236`）。

> 别把两层参数搞混：**`-e` 是 `dm.sh` 自己的入参**（内部转成 disql 的 `-E`）；
> **disql 本身没有 `-e`，只有 `-E`**。本文档里写 `$S -e` 的地方都是指包装脚本。
> 另外 `SPOOL` 写出的文件在**容器内**，宿主机要用 `docker cp <容器>:/tmp/x.txt ./` 取回。

## 三条铁律（都是踩过的坑）

1. **密码含 `@` 必须用双引号包住，且引号要原样到达 disql**：`USER/"P@ss#1"@host:5236`。
   如果整条命令再套一层 shell（`bash -lc '...'`），内层引号会被吃掉，disql 把 `P@ss#1@host`
   当成主机名，报 `comm_inet_server_connect_port ... [-70028] Create SOCKET connection failure`。
   `dm.sh` 用 argv 直传避开这个问题；手写时用
   `docker exec -i <ctr> env LANG=en_US.UTF-8 LD_LIBRARY_PATH=<disql 所在目录> <disql> ...`（不经 shell）。
2. **必须设 `LANG=en_US.UTF-8`（连同 `LC_ALL`）与 `LD_LIBRARY_PATH=<disql 所在目录>`**：容器 locale 默认 `POSIX`，
   disql 会按 GBK 解码 UTF-8 脚本，中文注释会"吞掉"收尾引号并报 `[-2048]/[-2007]`。
   disql 路径随发行方式不同：常见 `/opt/dmdbms/bin/disql`、`/home/dmdba/dmdbms/bin/disql`（`dm.sh` 自动探测）。
3. **脚本模式退出码恒为 0**：`disql \`file.sql` 和 `disql < file.sql` 即使 SQL 报错也返回 0。
   要判断成败只有两条路：用 `-E "..."`（退出码真实），或扫输出里的 `\[-[0-9]+\]|DISQL-[0-9]+`（`dm.sh -f` 已内建）。

## 一次性 SQL 与脚本

| 目的 | 命令 |
|---|---|
| 单条/多条 SQL | `$S -e "select user from dual; select count(*) from sys_user;"` |
| 执行脚本 | `$S -f init.sql` |
| 免登录进会话再 CONN | `$S -C ...` 或在交互模式里 `CONN USER/"PWD"@HOST:PORT` |
| 导出结果到文件 | 会话内 `SPOOL /tmp/out.txt` → 查询 → `SPOOL OFF` |

## 常用查询

```bash
$S -e "select table_name from user_tables where table_name like 'APP%';"        # 表清单
$S -e "select column_name, data_type, data_length, nullable from user_tab_columns
       where table_name='SYS_USER' order by column_id;"                         # 表结构（SQL 写法）
printf 'desc sys_user\n' | $S                                                  # 表结构（元命令走 stdin）
$S -e "call sp_tabledef('APP_SCHEMA','SYS_USER');"                             # 建表 DDL（换行是字面量 \n）
$S -e "select dbms_metadata.get_ddl('TABLE','SYS_USER','APP_SCHEMA') from dual;"  # 建表 DDL（可直接执行）
$S -e "select sf_get_case_sensitive_flag() as cs from dual;"                    # 期望 0（大小写不敏感）
$S -e "select para_name, para_value from v\$dm_ini where para_name in ('LENGTH_IN_CHAR','COMPATIBLE_MODE');"
$S -e "select sess_id, user_name, state from v\$sessions;"                      # 会话
$S -e "explain select count(*) from sys_user;"                                  # 执行计划
```

> ⚠️ `desc` / `set` / `spool` / `show` 是 **disql 元命令，不是 SQL**：写进 `-E "..."` 会报 `[-2007] Syntax error`。
> 元命令只能走脚本 / stdin / 交互模式：`printf 'desc t\n' | $S`、`$S -f x.sql`、`$S`。

完整的选项表、元命令、字典视图、错误码对照、MySQL→DM 方言差异见
[references/disql-reference.md](references/disql-reference.md)。

## 事务与写操作

- disql **默认 `AUTOCOMMIT OFF`**，但**进程正常退出时会提交**——`-E "update ..."` 跑完就已经落库了，
  「我还没 commit 所以没事」是错的。
- `-C "set autocommit on"` 不生效；要自动提交就写在脚本第一行 `set autocommit on`，或显式 `commit;`。
- 任何 `update/delete/drop/truncate` 之前，先用同样的 `where` 跑 `select count(*)`，确认影响面再执行。
- 对生产库执行写操作前必须让用户确认。

## 常见错误

| 错误做法 | 后果 |
|---|---|
| 照搬 `mysql -h H -P 3306 -u u -p` 参数 | disql 没有这些参数，登录串是 `USER/PWD@HOST:PORT` |
| 用 `-e` 而不是 `-E` | disql 无 `-e`；大小写敏感，SQL 直出只能 `-E` |
| 把 SQL 拼进 `bash -lc '...'` 且密码带 `@` | 引号被吃 → `[-70028]` 连不上 |
| 脚本跑完只看「没有 ERROR 字样」 | 退出码恒 0，必须扫 `[-xxxxx]` 或改用 `-E` |
| 在 `-E` 里写 `set autocommit on` | disql 元命令不是 SQL，`[-2007] Syntax error`（`desc`/`spool`/`show` 同理，走 stdin/脚本） |
| 多语句 `-E` 里混 DDL+DML | 实测会出现 `[-2104]` 误报 → DDL 一条一个调用 |
| MySQL 方言直接抄（`GROUP_CONCAT`、`SHOW TABLES`、反引号） | `[-2207]` / `[-2007]`；见 references §7 |

## 完成前自检

1. 命令原文 + 真实输出都贴出来了（不是"应该能跑"）；
2. 写操作后给出验证查询的结果（受影响行数 / `count(*)`）；
3. 连的是哪个实例（host:port + 用户 + schema，容器模式再写容器名）交代清楚；
4. 脚本模式是否扫到了 `[-xxxxx]` / `DISQL-xxxxx`，退出码是多少。

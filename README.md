# dm8-disql

**给达梦 DM8 的 `disql` 套一层安全、可脚本化的包装。**
它不重写任何 SQL，只把 disql 最容易踩的四个坑（密码引号、locale、`LD_LIBRARY_PATH`、脚本模式退出码恒 0）一次解决，并附带一份可被 AI Agent 直接加载的技能手册。

> 姊妹项目：[dm8-dmq](https://github.com/AbelKeithsun/dm8-dmq) —— 面向 **没有 disql 的机器**（尤其 macOS）的 JDBC 命令行客户端。

## 为什么需要它

disql 是达梦自带的命令行客户端（`mysql` / `psql` 的对等物），能力没问题，但作为**自动化组件**有四个硬伤：

1. 密码里带 `@` / `#` 时，登录串 `USER/PWD@HOST` 会被错误解析，报 `[-70028] Create SOCKET connection failure`；
2. 容器/精简镜像的 locale 默认 `POSIX`，disql 按 GBK 解码 UTF-8 脚本，中文注释会吞掉收尾引号，报 `[-2048]/[-2007]`；
3. 需要 `LD_LIBRARY_PATH` 指向 disql 所在目录，否则找不到 `libdisql_dll.so`；
4. **脚本模式退出码恒为 0**：`disql \`file.sql`、`disql < file.sql` 出了错也返回成功，CI 里等于没有门禁。

`dm.sh` 把上面四点全部包掉：argv 直传登录串、固定 UTF-8 locale、自动探测 disql 目录、脚本模式扫 `[-xxxxx]`/`DISQL-xxxxx` 并把退出码变成真实的 0/1。同时支持本机 disql 与「docker exec 进容器」两种运行位置。

## 特性

- `-e` 一次性 SQL（内部转 `-E`，退出码真实）、`-f` 脚本（错误模式检测后返回非 0）、stdin、交互式
- 登录串密码自动加双引号，彻底规避 `@`/`#` 解析问题
- 自动探测 disql：`PATH`、`/opt/dmdbms/bin`、`/home/dmdba/dmdbms/bin`、`$HOME/dmdbms/bin`，也可 `DM_DISQL` 指定
- 本机 / 容器双模式：`DM_CONTAINER=<容器名>` 即走 `docker exec`，否则本机执行
- 强制 UTF-8 locale，`-L` 只登录一次（脚本不再白等重试）
- 不内置任何默认账号/连接串，避免误连生产
- 仓库根目录的 [`SKILL.md`](SKILL.md) 可直接作为 Agent Skill 加载

## 环境要求

| 项 | 要求 |
|---|---|
| 操作系统 | Linux（装了达梦服务端/客户端，自带 disql）；macOS 请用容器模式或改用姊妹项目 dm8-dmq |
| disql | 随达梦安装，常见路径 `/opt/dmdbms/bin/disql` 或 `/home/dmdba/dmdbms/bin/disql` |
| 容器模式 | 本机有 Docker，且容器内有 disql |
| Shell | bash（macOS 自带 3.2 也兼容） |

## 安装 CLI

```bash
git clone https://github.com/AbelKeithsun/dm8-disql.git
cd dm8-disql
scripts/install.sh                 # 软链到 ~/.local/bin/dm-disql
dm-disql -h                        # 看到用法即安装成功
```

自定义目录 / 命令名：

```bash
scripts/install.sh /usr/local/bin          # 安装为 /usr/local/bin/dm-disql
scripts/install.sh ~/.local/bin dm         # 命令名改为 dm
```

如果 `~/.local/bin` 不在 PATH：

```bash
export PATH="$HOME/.local/bin:$PATH"   # 写进 ~/.zshrc 或 ~/.bashrc
```

`install.sh` 只创建符号链接（`~/.local/bin/dm-disql -> <repo>/scripts/dm.sh`），改 `dm.sh` 立即生效。

## 连接与运行位置

### 本机 disql（Linux）

```bash
export DM_USER=APP_USER
export DM_PASSWORD='P@ss#1'
export DM_DSN=db.example.com:5236
dm-disql -e "select 1 from dual;"
```

### 容器里的 disql（macOS 常用）

```bash
export DM_CONTAINER=my-dm8          # docker ps 里的容器名
export DM_USER=APP_USER
export DM_PASSWORD='P@ss#1'
export DM_DSN=localhost:5236        # 容器网络内可达地址
dm-disql -e "select 1 from dual;"
```

`DM_CONTAINER` 设置且容器在跑时自动走 `docker exec -i`；也可用 `DM_MODE=local|container` 强制。
注意：**容器内 `SPOOL` 写出的文件在容器里**，宿主机要用 `docker cp my-dm8:/tmp/x.txt ./` 取回。

## 安装成 Agent 技能

本仓是一个标准 Agent Skill（`SKILL.md` + `references/` + `scripts/`）：

```bash
# 方式 A：项目级
mkdir -p <你的项目>/.agents/skills
cp -R dm8-disql <你的项目>/.agents/skills/

# 方式 B：用户级（DSH 等）
cp -R dm8-disql ~/.agents/skills/

# 方式 C：Claude Code 风格目录
cp -R dm8-disql <你的项目>/.claude/skills/
```

安装后可直接对 Agent 说：

> 用 disql 连到达梦跑一下这个脚本，帮我看 `SYS_USER` 的表结构和建表 DDL；或者「disql 脚本报错了但退出码是 0，帮我查原因」。

技能只提供文档与脚本，CLI 仍需执行一次 `scripts/install.sh`（或直接调用仓库内的 `scripts/dm.sh`）。

## 用法

```bash
S=scripts/dm.sh

$S -e "select count(*) from sys_user;"                # 一次性 SQL，退出码真实
$S -e "select 1 from dual; select 2 from dual;"       # 多条语句用 ; 分隔
$S -f init.sql                                        # 脚本模式，出错返回 1
$S -C "set heading off" -e "select 1 from dual;"      # 附加 disql 设置
$S                                                    # 交互式
echo "select 1 from dual;" | $S                       # stdin
$S -d db.example.com:5236 -u OTHER -p 'PWD' -e "..."        # 临时连别的实例
```

### 参数与环境变量

| 参数 | 环境变量 | 说明 |
|---|---|---|
| `-u USER` | `DM_USER` | 用户名（必填） |
| `-p PWD` | `DM_PASSWORD` | 密码（必填；脚本自动加双引号） |
| `-d HOST:PORT` | `DM_DSN` | 服务端地址（默认 `localhost:5236`） |
| `-c CONTAINER` | `DM_CONTAINER` | 容器名；设置且容器在跑时走 `docker exec` |
| — | `DM_MODE` | `local` / `container` 强制运行位置 |
| — | `DM_DISQL` | disql 路径（默认自动探测） |
| — | `DM_LOCALE` | 默认 `en_US.UTF-8` |
| `-C "..."` | — | 登录前施加 disql 设置（可重复） |
| `-f FILE` | — | 执行 SQL 脚本 |
| `-e "SQL"` | — | 执行一次性 SQL（内部转 `-E`） |

退出码：`0` 成功、`1` SQL 出错（脚本模式由错误输出检测得出）、`2` 用法/环境错误。

## 事务语义（必须知道）

| 场景 | 结果 |
|---|---|
| 默认 `AUTOCOMMIT OFF` | 会话内不自动提交 |
| `-E "insert ...;"` 不写 commit，进程正常退出 | **数据可见**（正常退出会提交） |
| 脚本第一行 `set autocommit on` | 后续语句立即落库 |
| `-C "set autocommit on"` | **不生效**（登录时被重置） |
| `insert ...; rollback;` | 回滚生效（未开 autocommit 时） |

→ 自动化写入要么显式 `commit;`，要么在脚本里写 `set autocommit on`。
`dm.sh` 的 `-f` 模式不会替你改事务语义，只负责错误检测与退出码。

## 与 MySQL 的常见方言差异（`COMPATIBLE_MODE=4` 实测）

| MySQL | 达梦 DM8 |
|---|---|
| `GROUP_CONCAT(x)` | ✗ → `LISTAGG(x,',') WITHIN GROUP(ORDER BY x)` |
| `SHOW TABLES` | ✗ → `SELECT TABLE_NAME FROM USER_TABLES` |
| 反引号标识符 | ✗ → 双引号或不加引号 |
| `LIMIT n` / `IFNULL` / `DROP TABLE IF EXISTS` | ✓ 可用 |
| `varchar(N)` 长度 | ⚠️ `LENGTH_IN_CHAR=1` 时按 4N 字节卡上限，与 MySQL 严格 N 字符不等价 |

完整对照与字典视图速查见 [`references/disql-reference.md`](references/disql-reference.md)。

## 故障排查

| 现象 | 处理 |
|---|---|
| `[-70028] Create SOCKET connection failure` | 密码含 `@`/`#` 且引号没传到位；用 `dm.sh`（argv 直传）或 `USER/"PWD"@HOST` |
| `[-2048]/[-2007]` 且脚本含中文 | locale 不是 UTF-8；用 `dm.sh` 或显式 `LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8` |
| `libdisql_dll.so: cannot open shared object file` | 设置 `LD_LIBRARY_PATH=<disql 所在目录>`（dm.sh 已自动设置） |
| 脚本报错但退出码 0 | disql 脚本模式固有行为；用 `dm.sh -f`（扫错误输出）或改用 `-e`（转 `-E`） |
| 找不到 disql | 设 `DM_DISQL=/path/to/disql`，或用容器模式 `DM_CONTAINER=<容器名>` |
| 容器模式连不上 | `docker ps` 确认容器在跑；`DM_DSN` 用容器内可达的地址 |
| `SPOOL` 文件找不到 | 文件写在容器内，`docker cp <容器>:/tmp/x.txt ./` 取回 |

## 目录结构

```
dm8-disql/
├── SKILL.md                        # Agent 技能说明（触发场景 / 用法 / 铁律）
├── README.md
├── LICENSE
├── scripts/
│   ├── dm.sh                       # 包装脚本（本机 / 容器双模式）
│   └── install.sh                  # 软链到 PATH
└── references/
    └── disql-reference.md          # 选项 / 元命令 / 事务 / 错误码 / 方言差异
```

## 安全提示

- 本仓不内置任何账号、口令、主机名；连接信息一律由参数或环境变量提供。
- `-p` 会进 shell 历史与 `ps`，生产环境推荐 `export DM_PASSWORD=...` 或用有权限的凭据文件。
- 写操作前先用同条件 `select count(*)` 确认影响面；生产库的 `update/delete/drop/truncate` 必须人工确认。
- disql 正常退出会提交未提交事务，别把"没写 commit"当成回滚。

## License

[MIT](LICENSE) © 2026 AbelKeithsun

达梦、DM8、DIsql 是达梦数据库股份有限公司的商标/产品名，本项目与达梦官方无隶属关系。

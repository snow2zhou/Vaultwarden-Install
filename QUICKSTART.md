# Vaultwarden Linux 离线构建 · 统一快速开始

## 一句话流程

**Windows 准备构建包 → （有网 Linux 上补齐工具链）→ 传到目标 Linux → `./build-offline.sh` → 得到一键部署包。**

---

## 阶段 A：Windows 上准备离线素材（只需做一次）

按顺序：

1. **准备 web-vault / WinSW / cargo vendor**
   ```powershell
   cd packaging\deploy
   powershell -ExecutionPolicy Bypass -File prepare-offline.ps1
   ```
   已有 web-vault 时会自动跳过；vendor 不完整时可用 `-BuildRoot <源码目录> -UpdateLock` 重新生成。

2. **准备 Vaultwarden 源码**（若用自己下载的版本）
   - 解压 `vaultwarden-1.37.5.tar.gz` 到某目录
   - 把 `prepare-source-offline.bat` / `.ps1` 复制到该源码目录并双击，自动注入 bundled feature、更新 lock、生成 vendor
   - 或在 `package.config` 里设 `VaultwardenSourceDir=<源码目录>`

3. **选择/编辑配置**
   - 复制 `package.config.example` 为 `xxx.config`
   - 关键项：`Version`、`DbFeatures`、`CargoProfile`、`CargoJobs`（内存不足填 1）、`VaultwardenSourceDir`、`LinuxInstallPath`、`LinuxDataPath`、`RunUser`

4. **生成 Linux 构建包**
   ```powershell
   cd packaging\deploy
   build-linux-kit.bat
   # 选 1 选配置文件，或选 2 手动输入
   ```
   产物：`dist\Vaultwarden-Linux-BuildKit-<配置名>-<版本>-<时间戳>.tar.gz`

---

## 阶段 B：运行 build-offline.sh 之前，先确认三件事

把 `.tar.gz` 解压到**有网络**的 Linux/WSL 机器上，逐项检查：

| 前置条件 | 检查命令 | 不满足怎么办 |
|---|---|---|
| Rust 工具链 | `cargo --version` | 执行 `./prepare-toolchain.sh`（联网下载/复制工具链到 `toolchain/`） |
| CMake | `cmake --version` | 执行 `./prepare-buildtools.sh`（联网下载 CMake 到 `buildtools/`）。GitHub 被重置时会自动试 cmake.org；也可手动下载 `cmake-*-linux-x86_64.tar.gz` 放进 `buildtools/` 后重跑，或用 `CMAKE_URL=<地址>` 指定源 |
| Perl | `perl -v` | `vendored_openssl` 需要；用系统包管理器安装（一般已自带） |
| C++ 编译器 | `c++ --version` | `pg_bundled` / `mysql_bundled` / `vendored_openssl` 需要；执行 `sudo apt install -y build-essential` 或 `sudo yum install -y gcc-c++` |
| PostgreSQL 客户端开发库（`DbFeatures` 含 `postgresql`） | `pkg-config --exists libpq` 或 `pg_config --version` | `sudo apt install -y pkg-config libpq-dev`；RHEL/Rocky：`sudo dnf install -y pkgconf-pkg-config libpq-devel`；Alpine：`sudo apk add pkgconf libpq-dev` |
| MySQL/MariaDB 客户端开发库（`DbFeatures` 含 `mysql`） | `pkg-config --exists libmariadb \|\| pkg-config --exists mysqlclient` | `sudo apt install -y pkg-config libmariadb-dev`（或 `default-libmysqlclient-dev`）；RHEL/Rocky：`sudo dnf install -y pkgconf-pkg-config mariadb-connector-c-devel`；Alpine：`sudo apk add pkgconf mariadb-dev` |

> `build-offline.sh` 编译前会自动检测上述数据库客户端开发库，`install.sh` / `update.sh` / `reinstall.sh` 运行前会检测目标机运行库（PostgreSQL：`libpq5`/`libpq`；MariaDB/MySQL：`libmariadb3`/`mariadb-connector-c`）。缺失时脚本会打印安装命令并等待：装好后按回车自动重试，输入 `q` 退出；非交互环境直接中止。

```bash
tar -xzf Vaultwarden-Linux-BuildKit-xxx.tar.gz
cd Vaultwarden-Linux-BuildKit-xxx
chmod +x *.sh

./prepare-toolchain.sh      # cargo 可用时跳过
./prepare-buildtools.sh     # cmake 可用时跳过
```

> `prepare-toolchain.sh` / `prepare-buildtools.sh` 需要网络。如果目标机本来就**完全离线**，必须在另一台有网的 Linux 机器上先跑完这两个脚本，再重新打包传过去。

> 更省事的做法：提前把 `cmake-4.5.1-linux-x86_64.tar.gz` 放到 `packaging\deploy\offline-cache\`，`build-linux-kit.bat` 会自动把它放进构建包的 `buildtools/`，目标机无需联网下载 CMake。

---

## 阶段 C：在目标 Linux 上编译并生成部署包

```bash
./build-offline.sh
```

生成：

```
Vaultwarden-Linux-<版本>-<时间戳>.tar.gz
Vaultwarden-Linux-<版本>-<时间戳>/
```

脚本**不会自动安装**。编译完成后会同时生成部署目录和 `.tar.gz` 压缩包。如需安装到本机，进入目录单独执行：

```bash
cd Vaultwarden-Linux-<版本>-<时间戳>
sudo bash install.sh
```

脚本已兼容 `sudo bash build-offline.sh`，但推荐普通用户编译、再单独 `sudo bash install.sh`。

---

## 阶段 D：把部署包复制到其他 Linux 机器

```bash
tar -xzf Vaultwarden-Linux-xxx.tar.gz
cd Vaultwarden-Linux-xxx
sudo bash install.sh
```

之后：

```bash
sudo bash update.sh              # 升级
sudo bash uninstall.sh           # 卸载（默认保留数据）
sudo bash reinstall.sh           # 重装
sudo bash reset-admin-password.sh # 重置管理页密码
```

---

## 常见问题速查

| 现象 | 原因 | 处理 |
|---|---|---|
| 未找到 cargo | sudo 重置 PATH，或没装 | 别用 sudo；或 `./prepare-toolchain.sh` |
| `cmake not installed` | 缺 CMake | `./prepare-buildtools.sh` |
| manifest / feature 报错 | Cargo.lock 被完整重建 | 从原包恢复 Cargo.lock，重跑准备脚本 |
| 健康检查卡住 | 服务端没监听（数据库/端口） | 看 `Vaultwarden-service.err.log` |
| `failed to find tool "c++"` | 缺 C++ 编译器 | `sudo apt install -y build-essential` 或 `sudo yum install -y gcc-c++`；非标准路径可设 `CXX=/path/to/c++` |
| `signal: 9, SIGKILL` / rustc 被杀 | 内存不足（release 的 fat LTO 很吃内存） | `build.config` 改 `CargoProfile=release-low`；必要时加 `CargoJobs=1` |
| 缺少 vaultwarden | 用了 Windows 包 | 走本 Linux 构建包流程 |

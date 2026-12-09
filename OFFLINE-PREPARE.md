# Vaultwarden 离线构建准备说明

`package.bat` 构建离线部署包时需要两类外部内容：**web-vault 前端**和 **Cargo 依赖**。都可以事先准备到本地，构建时不再联网。

## 一键准备（推荐，需联网运行一次）

```powershell
cd packaging\deploy
powershell -ExecutionPolicy Bypass -File prepare-offline.ps1
```

该脚本会自动完成下面表格里的 1、2 两项，并生成 `.cargo` 替换配置。之后构建全程离线。

如果你要用**自己下载的 Vaultwarden 源码**（而不是本仓库源码）构建，最简单的方式：把 `prepare-source-offline.bat` 和 `prepare-source-offline.ps1` **复制到解压后的源码根目录，双击 bat**。它会自动注入 bundled feature、更新 `Cargo.lock` 并为这份源码生成 vendor；放在 `offline-cache\vaultwarden-src\<tag>\` 下时会自动找到 `offline-cache`，否则会提示你输入路径。

手动等价命令如下：

```powershell
powershell -ExecutionPolicy Bypass -File prepare-offline.ps1 `
  -BuildRoot 'F:\Programs\Vaultwarden\packaging\deploy\offline-cache\vaultwarden-src\vaultwarden-1.37.5'
```

- `-BuildRoot`：指定 `cargo vendor` 在哪个源码目录执行（需含 `Cargo.toml`）；不指定则用本仓库根目录
- `-UpdateLock`：vendor 前联网执行 `cargo fetch`，**保留源码原有依赖版本，只增补新 feature 的依赖**（默认行为）
- `-RegenerateLock`：完整重建 `Cargo.lock`，**会把依赖升到最新版，可能与旧源码不兼容**（如 `html5gum` / `rustls` 报错），仅在确实需要时使用
- `-SkipWebVault`：已有 web-vault 时只做 vendor

> 若之前误跑了完整重建导致编译失败，从原 tar.gz/zip 里把 `Cargo.lock` 解压回源码目录，再重新执行准备脚本即可。

## 版本更新（Vaultwarden / web-vault）

当前机制：**Vaultwarden 是编译本仓库源码**，配置里的 `Version` 只是产物命名标签，脚本不会自动更新源码；**web-vault** 由 `WebVaultVersion` 指定并从 GitHub 下载或读本地缓存。所以两者都可能「过期」。

### 方式 A：自动拉最新版（推荐）

```powershell
cd packaging\deploy
powershell -ExecutionPolicy Bypass -File fetch-latest.ps1
```

它会查询两个 GitHub 仓库的 `releases/latest`，把最新版源码解压到 `offline-cache\vaultwarden-src\<tag>\`、web-vault 解压到 `offline-cache\web-vault\`，必要时给源码注入 `pg_bundled`/`mysql_bundled`，并写出 `offline-cache\versions.json`。

然后在配置里设置（脚本结束时会打印确切路径）：

```
VaultwardenSourceDir=<打印出的源码目录>
UseFetchedVersions=1
```

之后双击 `package.bat` 即可用**最新版源码 + 最新版 web-vault**构建。以后重跑 `fetch-latest.ps1` 就自动升级。

两者不是严格绑定的，但官方镜像会固定一个测过的组合。如果想用 **Vaultwarden 源码里指定的 web-vault 版本**（可从 `docker/Dockerfile.debian` 读到，例如 `v2026.11.0`）而不是 web-vault 仓库的最新版，加参数：

```
powershell -ExecutionPolicy Bypass -File fetch-latest.ps1 -UseMatchedWebVault
```

生产环境推荐这个配套模式；都用最新版通常也行，但新前端刚发布时可能短暂调用旧服务端没有的接口。

### 方式 B：手动放置最新版

1. Vaultwarden 源码：`https://github.com/dani-garcia/vaultwarden/releases` 下载 `Source code (tar.gz)`，解压到任意目录，如 `D:\src\vaultwarden-1.x.x`
2. web-vault：`https://github.com/dani-garcia/bw_web_builds/releases` 下载 `bw_web_vXXXX.tar.gz`，把解压出的 `web-vault` **目录内容**放到 `offline-cache\web-vault\`
3. 配置里填：
   ```
   VaultwardenSourceDir=D:\src\vaultwarden-1.x.x
   WebVaultVersion=v2026.xx.x
   Version=1.x.x
   ```
4. 如果手动下载的源码 `Cargo.toml` 里没有 `pg_bundled`/`mysql_bundled`，需要自己加上（或先用方式 A 让脚本注入一次）。

留空 `VaultwardenSourceDir` 则继续用本仓库源码，行为与之前完全一致。

## cargo vendor 很慢？用本机缓存模式（推荐）

`cargo vendor` 会把 `Cargo.lock` 里**全部 crate**（几百个，含 `openssl-src`、`wasm-bindgen` 等大块头）下载后**逐个解包**到 vendor 目录，Windows Defender 还要逐个扫描，所以很慢；如果另一个 cargo 进程占着缓存锁，还会先卡在等待上。

更快的办法是**跳过 vendor，直接复用 cargo 自己的缓存**：

1. 联网时先执行一次 `cargo fetch`（只下载 `.crate` 压缩包，不逐个解包到 vendor，明显更快）
2. 在配置文件里设置：
   ```
   CargoUseLocalCache=1
   ```
3. 构建脚本会改用 `cargo build --offline`，直接从 `%USERPROFILE%\.cargo\registry` 读取，**完全跳过 vendor 步骤**

如果 `cargo vendor` 已经卡住又不想等，可以按 `Ctrl+C` 中断，改用此模式。`prepare-offline.ps1 -SkipCargo` 可以只准备 web-vault 而不跑 vendor。

## 手动准备清单

| # | 内容 | 从哪里下载 | 放到哪里 | 说明 |
|---|---|---|---|---|
| 1 | web-vault 前端 | `https://github.com/dani-garcia/bw_web_builds/releases/download/v2026.10.1/bw_web_v2026.10.1.tar.gz` | `packaging\deploy\offline-cache\web-vault\` | 把 tar.gz 解压后的 **`web-vault` 目录里的内容**（含 `index.html`）复制进去，不要再套一层 `web-vault` 子目录。版本要与配置的 `WebVaultVersion` 一致 |
| 2 | Cargo 依赖（crates.io 全部 crate） | 联网执行 `cargo vendor --versioned-dirs packaging\deploy\offline-cache\cargo-vendor`，把命令输出的 TOML 配置保存为 `packaging\deploy\offline-cache\cargo-config.toml` | `offline-cache\cargo-vendor\` + `offline-cache\cargo-config.toml` | 无需逐个下载；`prepare-offline.ps1` 已自动做这件事。`cargo-config.toml` 必须存在，构建才会走 `--offline` |
| 3 | mimalloc（仅 `enable_mimalloc` feature 需要） | `https://github.com/microsoft/mimalloc`，版本固定在 `Cargo.toml` 的 `rev` | 由 `cargo vendor` 自动放进 `cargo-vendor\`，无需手动放置 | 当前配置未启用该 feature，可忽略 |
| 4 | Rust 工具链 1.100.0 | `https://rustup.rs`，按仓库 `rust-toolchain.toml` 自动安装 | 安装到系统（`%USERPROFILE%\.cargo` / `.rustup`） | 只需一次；离线构建时 rustup 不再下载 |
| 5 | 构建工具 | Perl：`https://strawberryperl.com/`；CMake：`https://cmake.org/download/`；MSVC Build Tools | 系统安装，装完**重开终端刷新 PATH** | `vendored_openssl` 从源码编译 OpenSSL **必须 Perl**（否则报 `perl not found`）；`pg_bundled` / `mysql_bundled` 编译客户端库需要 CMake；MSVC 工具链用于链接 |
| 6 | WinSW（Windows 服务包装器） | `https://github.com/winsw/winsw/releases/download/v2.12.0/WinSW-x64.exe` | `packaging\deploy\offline-cache\WinSW-x64.exe` | `prepare-offline.ps1` 会自动下载；打包时会被放进离线包，安装时**不再联网**。否则 `install.bat` 会在 `[3/4] 注册服务` 阶段因下载而长时间卡住 |

## 构建时的查找顺序

**web-vault**：`-Bundle` 现成包内自带 → `WebVaultLocalDir`（配置）→ `offline-cache\web-vault`（默认）→ 联网下载。

**Cargo 依赖**（按优先级）：
1. `CargoUseLocalCache=1` → `cargo build --offline`，直接用 `%USERPROFILE%\.cargo\registry`，最快，无需 vendor
2. `offline-cache\cargo-config.toml` 存在 → `--offline --config` 从 `cargo-vendor` 读取
3. 都没有 → 联网构建

手动下载单个 crate 的 URL 格式：`https://static.crates.io/crates/<名称>/<名称>-<版本>.crate`，放到
`%USERPROFILE%\.cargo\registry\cache\index.crates.io-1949cf8c6b5b557f\`。
但离线解析还需要 `registry\index\...\.cache\` 里的索引元数据，所以**逐文件手动下载很容易漏**；更实际的做法是把另一台已构建成功机器的整个 `%USERPROFILE%\.cargo\registry`（以及用到的 `.cargo\git`）复制过来。git 依赖（如 mimalloc）缓存在 `%USERPROFILE%\.cargo\git\db` 和 `checkouts`。

## 构建

双击 `package.bat` → 选 `1` → 选择配置文件。产物位于 `packaging\deploy\dist\`，默认压缩为 `Vaultwarden-<配置名>-<版本>-<yyyyMMdd-HHmmss>.tar.gz`（配置 `ArchiveFormat=zip` 可改回 zip）。配置名取自 `package.config` 文件名并去掉 `package-` 前缀，例如 `package-linux.config` → `Vaultwarden-linux-1.37.5-20261207-143022`。每次构建都带时间戳，不会覆盖旧包。zip 内保留同名顶层文件夹，解压后进入该文件夹即可安装。包内会自动生成 `install-windows.config` 与 `install-linux.config`，内容来自所选配置。

日志出现下面两行即表示完全离线：

```
使用本机 cargo 缓存（--offline，跳过 vendor）
使用本地 web-vault：...（不下载）
```
若用 vendor 模式，第一行会是 `使用本地 cargo vendor：...（--offline）`。

若要把离线依赖整体搬到另一台机器，复制整个 `packaging\deploy\offline-cache\` 目录即可；里面的 `cargo-config.toml` 含 vendor 目录路径，路径变化时需重新运行 `prepare-offline.ps1` 生成。

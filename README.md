# Vaultwarden Linux 离线构建包工具

> **先看 [QUICKSTART.md](./QUICKSTART.md)** — 包含从 Windows 准备、到 Linux 编译、再到安装/更新的完整顺序与前置脚本清单。


用途：在 Windows 上把 **源码 + cargo vendor + web-vault + 生命周期脚本** 打成一个 zip；上传到 Linux 后解压，运行 `build-offline.sh` 即可**完全离线编译**，生成可复制到其他 Linux 机器的一键安装/更新/卸载/重装包，并可选择顺带装到本机。

## 一、Windows 端：生成构建包

1. 先确保已准备好：
   - 已解压的 Vaultwarden 源码（含 `Cargo.toml`、`Cargo.lock`，且已注入 bundled feature）
   - `packaging\deploy\offline-cache\cargo-vendor\`
   - `packaging\deploy\offline-cache\web-vault\`
2. 复制一份打包配置，例如 `package-geniuses-release-low.config`，确认其中：
   ```
   VaultwardenSourceDir=<源码目录>
   LinuxInstallPath=/opt/vaultwarden
   LinuxDataPath=/var/lib/vaultwarden
   RunUser=vaultwarden
   DbFeatures=...
   CargoProfile=release-low
   ```
3. 双击 `build-linux-kit.bat`，或命令行：
   ```powershell
   powershell -ExecutionPolicy Bypass -File build-linux-kit.ps1 -Config <配置文件>
   ```
4. 产物在 `packaging\linux-kit\dist\Vaultwarden-Linux-BuildKit-<配置名>-<时间戳>.tar.gz`（默认 tar.gz，更快；需要 zip 可在配置里设 `ArchiveFormat=zip`）

## 二、Linux 端：编译并生成部署包

> 如果目标 Linux 机器缺少编译工具，先在**有网络**的 Linux 机器上解压构建包并执行：
> ```bash
> chmod +x prepare-toolchain.sh prepare-buildtools.sh
> ./prepare-toolchain.sh      # 没有 Rust 时执行，复制工具链到 toolchain/
> ./prepare-buildtools.sh     # 把 CMake 下载到 buildtools/（bundled 依赖必需）
> ```
> 再打包传到目标机。`build-offline.sh` 会自动使用包内工具链与 CMake。
> `vendored_openssl` 还需要系统 perl（一般 Linux 自带）。

```bash
tar -xzf Vaultwarden-Linux-BuildKit-xxx.tar.gz
cd Vaultwarden-Linux-BuildKit-xxx
chmod +x build-offline.sh
./build-offline.sh
```

生成：

```
Vaultwarden-Linux-<版本>-<时间戳>.tar.gz
Vaultwarden-Linux-<版本>-<时间戳>/
```

该目录内含：`vaultwarden`（Linux 二进制）、`web-vault/`、`install.sh`、`update.sh`、`uninstall.sh`、`reinstall.sh`、`reset-admin-password.sh`、`deploy.config`、`install-linux.config`、`db-features.txt`、`vaultwarden.conf`（Nginx 示例）。

## 三、安装

**复制到其他机器：**
```bash
tar -xzf Vaultwarden-Linux-xxx.tar.gz
cd Vaultwarden-Linux-xxx
sudo bash install.sh
```
`install.sh` 会先让你选「按配置文件安装 / 手动交互」；配置文件即包内的 `install-linux.config`。

**编译脚本不会自动安装。** 编译完成后会同时留下部署目录和 `.tar.gz` 压缩包；如需安装，进入目录单独执行：

```bash
cd Vaultwarden-Linux-<版本>-<时间戳>
sudo bash install.sh
```

## 四、说明

- 编译使用包内 `cargo-vendor`，脚本会生成临时 `cargo-config-linux.toml`，路径自动指向当前 kit 目录，**不依赖 Windows 上生成的绝对路径配置**
- 生成的 `db-features.txt` 记录本包编译进去的数据库后端，安装/重装/更新前会检测对应运行库；Windows 打包默认 `BundleDbDlls=1`，会把 `libpq.dll` / `libmariadb.dll` 及其 OpenSSL、VC 运行库等依赖一起打包，目标机无需另装数据库客户端
- 安装目录提供 `restore-backup.bat` / `restore-backup.sh`，可从备份目录一键恢复数据并重启服务
- Nginx 配置证书路径是占位值，启用前需修改并 `nginx -t`
- Web Vault 必须 HTTPS；生产环境建议在反代上启用 TLS

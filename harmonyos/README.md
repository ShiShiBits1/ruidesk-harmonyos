# 睿桌连线 · HarmonyOS 7.0

睿桌连线是基于 RustDesk 开源项目独立开发的 HarmonyOS 客户端。ArkTS / ArkUI 负责连接、设备、共享屏幕和设置，C++ NAPI 将操作传给 Rust 核心。应用包名为 com.shishibits.ruidesk。

## 功能范围

- 输入对方设备的 RustDesk ID 后，通过对方设备确认、密码或双重验证建立会话。
- 接入远程桌面、键鼠输入、文件传输，以及自建 ID / 中继 / API 服务器和公开密钥配置。
- 局域网直连可在首页输入远端电脑的 IP。远端须启用 RustDesk 的直连功能。
- 支持最近设备、收藏、主动发现同网段 RustDesk 设备，以及单次连接强制中继。最近设备和收藏保存在鸿蒙应用沙箱内。
- 同一 RustDesk ID 或地址在最近设备中只占一行。点设备直接远程控制，右侧三点提供文件传输、查看摄像头和设备管理。列表可左滑管理设备，显示视图可切换为卡片、列表或紧凑列表。
- 登录后可从兼容的 RustDesk API 读取个人及共享地址簿、可访问设备。地址簿在客户端为只读，收藏、重命名和每台设备的中继偏好保存在本机。
- 连接页和设备页显示 ID 服务器探测结果，前台每 30 秒刷新，也可手动刷新。设备列表按 RustDesk 在线查询回执显示在线或离线。局域网发现保留短时在线状态，未能确认的设备显示状态未知。
- 支持官方格式的服务器配置串，可用系统粘贴按钮导入，核对后再保存。也可从设置页复制配置串。
- 设置按常规、安全、网络、显示、账户和关于分组。网络页可配置 ID / 中继服务器、WebSocket、TLS 回退和 UDP 注册方式。
- 账户页按 RustDesk 账户 API 登录，支持账号密码、邮件验证码和验证器动态码。登录密码只在提交时使用，选择保持登录时由鸿蒙资产服务保存会话令牌。
- 手机可以发起屏幕共享。用户先授权系统采集，再逐一确认接入请求。手机和平板共享为仅查看。受支持的鸿蒙 PC/二合一设备可为指定查看者开启键鼠控制，需要系统输入授权。返回应用首页后共享继续，首页入口可查看状态和待确认请求。手动停止共享、系统结束采集或关闭应用时，采集和接入会话随之结束。
- 本包面向 ARM64 设备。首页、共享屏幕和服务器设置的导航标题栏，悬浮标签栏、设备菜单和重命名面板接入 API 26 的系统沉浸光感。实际效果随系统设置和设备材质等级变化，可在 HiLog 的 `DeskLinkAbility` 标签下查看启动时的材质状态。

## 与官方移动端的对齐范围

参考 [RustDesk 1.5.4 移动端入口](https://github.com/rustdesk/rustdesk/blob/1.5.4/flutter/lib/mobile/pages/home_page.dart) 和 [官方设备列表](https://github.com/rustdesk/rustdesk/blob/1.5.4/flutter/lib/common/widgets/peer_tab_page.dart)。

网络菜单及开关语义参考 [桌面设置源码](https://github.com/rustdesk/rustdesk/blob/1.5.4/flutter/lib/desktop/pages/desktop_setting_page.dart) 和 [高级设置文档](https://rustdesk.com/docs/en/self-host/client-configuration/advanced-settings/)。

| 能力 | 本版本状态 |
| --- | --- |
| 远程桌面、键鼠、认证、文件传输、摄像头 | 复用现有 RustDesk 会话和鸿蒙页面，按对端能力显示。 |
| 最近连接、收藏、局域网发现 | 已接入。发现使用 RustDesk 官方局域网发现消息，按点击发起。 |
| 自建服务器、中继、配置导入导出 | 支持手动编辑、剪贴板导入导出和单次强制中继。 |
| WebSocket、TLS 回退、禁用 UDP | 在设置中读写 Rust 核心的实际选项。禁用 UDP 用于 ID 服务器注册。 |
| RustDesk 账户 | 使用设置中的 API 服务器，支持账号登录、邮箱或动态码验证、会话恢复与退出。自建部署需要提供 Pro 账户 API 或兼容实现。 |
| 本机屏幕共享 | 支持系统采集授权和逐一确认观看请求。设备控制仅适用于支持系统授权的鸿蒙 PC/二合一设备。 |
| 尚未对齐 | SOCKS5/HTTP(S) 代理、桌面打印机、会话聊天、OIDC、服务端地址簿编辑和共享密码自动填充、扫码配置及 Wake-on-LAN。 |

## 源码与核心

- 原生移植基线 [RustDesk PR #17331](https://github.com/rustdesk/rustdesk/pull/17331)，移植分支提交 f566dcbb5993c8acb8e7fc013a93d9c135435d19。
- 0.2.8 及此前的 HAP 使用维护者 [v1.0.5 ARM64 发布包](https://github.com/zacksleo/rustdesk_harmonyos/releases/tag/v1.0.5) 中的 librustdesk.so。对应 [Rust 核心源码](https://github.com/zacksleo/rustdesk_harmonyos/tree/e7a180ecc0be7e43d744688fb42cc8e9a01d0a6b)，其 hbb_common 子模块锁定在 75ef5d8cd9b2e817047fb2eb4c2a1cdac7141dbf。
- 上游发布包 SHA-256 为 2df3ab616e756e731a8259b6764b3aded944ce741d5338ec04dc8d323b6b3583。提取后的 librustdesk.so SHA-256 为 186892cc4cc1a277a68240fde3f6984ece09958d415e12833c9756113d41a893。
- 0.2.9 的 ARM64 核心从同一源码基线重编，增加系统画布跟随旋转和按帧尺寸处理。支持该策略时，横竖屏切换复用当前屏幕共享授权。旧核心或不支持该策略的系统仍需按提示重新授权。
- NAPI 校验会话所需符号。v1.0.5 使用命名按键路径。使用导出 ohos_input_hid_key 的新核心时，物理键位可走 HID 路径。
- 项目采用 [GNU AGPL v3](../LICENCE)。

## Windows 构建

本地使用 DevEco Studio 26.0.1 的 Release SDK 编译，通过 ArkTS、CMake/Ninja、HAP 打包和结构检查。应用最低和目标 API 都是 26.0.0。Hvigor 拒绝含中文的项目路径，构建脚本默认暂存到系统临时目录下的 DeskLinkHarmony26。可用 -BuildDirectory 指定其他英文目录。

已提取发布核心时，从仓库根目录执行：

~~~powershell
.\harmonyos\build-hap.ps1 -DevEcoRoot 'C:\Program Files\Huawei\DevEco Studio' -CoreLibrary '.\harmonyos\client\prebuilt\librustdesk.so'
~~~

输出位于 harmonyos/dist。也可以从源码构建核心：

1. 执行 git submodule update --init --recursive，并准备 Git Bash、Rust 和 Visual Studio C++ Build Tools。
2. 在 Git Bash 中添加 Rust 目标 rustup target add aarch64-unknown-linux-ohos。将 OHOS_SDK_ROOT 指向 DevEco 的 sdk/default/openharmony 目录，将 OHOS_NDK_HOME 指向其 native 子目录。NDK 路径需要去掉空格，可通过本机目录联接提供。
3. 从仓库根目录执行 bash harmonyos/client/build-ohos-deps.sh 和 bash harmonyos/client/build-rust.sh。脚本分别准备编解码、libsodium 依赖并输出 client/out/aarch64-ohos/librustdesk.so。
4. 再执行 build-hap.ps1，省略 -CoreLibrary 即使用源码构建的 librustdesk.so。

## 签名与验收

在 DevEco Studio 打开英文暂存目录，连接并授权鸿蒙 7.0 真机，在 File → Project Structure → Signing Configs 使用华为帐号配置自动签名，再运行 entry。调试签名的配置文件需要包含目标设备。详见 [华为开发者自动签名文档](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/ide-signing-auto/)。

签名配置就绪后，给上述 PowerShell 构建命令增加 -Signed，并沿用配置签名时的暂存目录。设备调试包和未签名包都输出到 harmonyos/dist。

使用已签名的 HAP 进行命令行安装和启动：

~~~text
hdc list targets
hdc -t <设备> install <已签名的HAP>
hdc -t <设备> shell aa start -b com.shishibits.ruidesk -m entry -a ControllerAbility
~~~

编译验收可检查 HAP 的 API 目标、libs/arm64-v8a 下的原生库，以及 ets/modules.abc。设备验收依次验证启动、连接已授权的电脑、密码提示、画面、触控键盘、断开重连和文件传输。

2026-12-07 在 Pura 70 Ultra（HarmonyOS 7.0.0.111，ARM64）上完成调试包安装、冷启动、网络设置页和 Windows 局域网直连验收。已在 XComponent 上确认渲染出远端画面。设备 ID 连接的本次尝试返回地址解析错误，文件传输也待做端到端验收。

0.2.0 在同一手机上验证原生浮动标签栏、设备列表、收藏，以及从最近设备发起的 Windows 局域网直连。屏幕共享在用户授权后启动，并通过按钮停止。服务器配置串按官方格式做了编解码兼容性检查。局域网发现完成了手机上的发起和结束流程，本次所在网络无实机响应。另一台设备观看手机共享画面的端到端流程仍待验收。

0.2.1 在同一手机上验证了设置分类、服务器子页及返回、三个网络开关和两个会话偏好开关。WebSocket 和禁用 UDP 在应用重启后读回正确。测试后恢复了各开关状态。网络协议的端到端验证仍待完成。

0.2.2 在同一手机上验证了等待授权提示、授权后显示悬浮球、按钮居中、拖动、打开工具菜单以及从菜单断开 Windows 会话。真机账户页确认了登录表单和已登录状态。邮箱验证码、验证器动态码、会话恢复及登出同时使用本地模拟 RustDesk API 验证。

0.2.3 在同一手机上验证了最近设备去重、点击设备直连 Windows、三点菜单、列表左滑、三种设备视图和重启后的视图恢复。测试账户的地址簿和可访问设备各读到 3 台设备。

0.2.4 在同一手机上确认当前 ID 服务器返回有效回执，最近设备显示 3 条在线和 1 条状态未知。在线查询的 TCP 分片、跨字节位图、离线位与响应缺失使用本地模拟服务验证。

# WiFiSwitch

[![Latest release](https://img.shields.io/github/v/release/sdricky-dev/WiFiSwitch?label=release)](https://github.com/sdricky-dev/WiFiSwitch/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

WiFiSwitch 是一个原生 macOS 菜单栏小工具：为常用的 Wi‑Fi 记住 IPv4 上网配置（IP、掩码、路由器，以及 DNS 和搜索域）。连接某个 Wi‑Fi 后保存一次，之后回到这个网络时，后台助手会按保存的规则自动切换为“自动获取 IP（DHCP）”或“固定当前 IP”。

> 需求中提到的 “sip / sid” 在这里按 Wi‑Fi 的 **SSID（网络名称）** 处理。macOS 14 起，读取 SSID 需要“定位服务”授权；WiFiSwitch 只把该权限用于识别当前 Wi‑Fi 名称和匹配规则，不会记录位置。

![WiFiSwitch 状态面板（界面预览模式）](docs/screenshots/02-dashboard.png)

## 功能

- 记录当前连接的 Wi‑Fi（SSID）并保存对应规则。
- 两种方式可选：
  - **自动获取 IP（DHCP）**：下次连接该 Wi‑Fi 时自动切回 DHCP。
  - **固定当前 IP**：保存当时这套可正常上网的配置——IPv4 地址、子网掩码、路由器、DNS 服务器和 DNS 搜索域——之后连接时恢复整套配置，IP 固定不变。
- 保存或重新启用当前 Wi‑Fi 的规则时立即应用；停用或删除规则不会改动当前网络设置。
- 菜单栏窗口显示当前网络、当前生效的上网方式、已保存规则和上次自动应用记录。
- 即使当前未连接 Wi‑Fi，或 macOS 暂时隐藏了网络名称，也可以点击“新建规则”手动填写 SSID 与 IPv4 配置。
- 菜单栏应用每 2 秒通过定位权限 + CoreWLAN 读取当前 SSID 并报告给后台助手；后台助手由 `launchd` 常驻，负责以 root 权限执行网络切换。**请保持 WiFiSwitch 在菜单栏运行**（关闭面板不会退出应用）。
- 规则只保存在本机，不需要联网，也不会把 Wi‑Fi 或规则信息上传到任何服务器。

## 系统要求

- macOS 13 或更高版本。
- 从 [Releases](https://github.com/sdricky-dev/WiFiSwitch/releases/latest) 下载的发布包是 **Apple Silicon（arm64）** 构建；Intel Mac 请在对应机器上执行 [从源码构建](#从源码构建)。
- 首次安装后台助手时需要管理员密码。
- 首次读取 Wi‑Fi 名称时需要允许定位权限；如果之前拒绝过，可在“系统设置 → 隐私与安全性 → 定位服务”中重新允许 WiFiSwitch。
- 本构建使用 ad-hoc 签名，未经过 Apple 公证。如果从网络下载后系统阻止打开，请在 Finder 中右键应用并选择“打开”，或到“系统设置 → 隐私与安全性”中允许。

## 首次使用

1. 前往 [Releases](https://github.com/sdricky-dev/WiFiSwitch/releases/latest) 下载 `WiFiSwitch-1.2.0-macOS-arm64.zip` 并解压，把 `WiFiSwitch.app` 放到固定位置（建议 `/Applications`）。如果之前装过旧版，请先从菜单栏退出旧版，再用新版替换；不要同时运行多个副本；授权定位后也不要再移动 App。
2. 打开 WiFiSwitch 并点击菜单栏图标。应用没有 Dock 图标，菜单栏图标是“Wi‑Fi 信号 + 切换开关”。
3. 安装或更新后台助手：
   - 首次使用：点击 **安装后台助手**，在自动打开的“终端”中输入管理员密码。
   - 从旧版（1.0.0 / 1.1.0）升级：应用会提示“后台助手需要更新”，点击 **更新后台助手** 并输入管理员密码。已保存的规则会保留。
4. 如果窗口出现“读取 Wi‑Fi 名称需要定位权限”，点击 **允许读取 Wi‑Fi 名称**，在系统弹窗中选择允许。若之前拒绝过，按界面提示打开“系统设置 → 隐私与安全性 → 定位服务”并允许 WiFiSwitch。授权后 1–2 秒会显示当前 Wi‑Fi 名称。
5. 连接到要记录的 Wi‑Fi，等待它取得 IPv4 地址；当前卡片会显示“Wi‑Fi 已连接”或网络名称，以及 IP、子网掩码、路由器、DNS 和搜索域。
6. 点击 **为当前网络创建规则**（也可以使用规则列表右上角始终可见的 **新建规则**），选择：
   - **自动获取 IP（DHCP）**；或
   - **固定当前 IP**（使用本次连接获取的 IP 地址、子网掩码、路由器、DNS 和搜索域）。
7. 点击 **保存并应用**。如果当前配置和所选方式一致，不会重复执行系统命令。

> macOS 会把定位授权绑定到 App 的签名和所在路径。本构建使用本地 ad-hoc 签名，重新构建或移动 App 后可能需要重新授权；请先把最终 App 放到计划长期使用的位置（如 `/Applications`）再授权。

### 菜单栏操作

- 左键点击菜单栏图标：打开或收起规则面板。
- 右键点击菜单栏图标：可打开面板或退出应用。
- 列表中的开关可随时启用/停用对应规则；停用不会修改当前网络。
- 编辑规则需要先连接到对应 Wi‑Fi，修改后点击“保存并应用”。
- 删除规则只会移除保存的记录，不会断开当前 Wi‑Fi，也不会改动当前网络设置。
- 关闭面板不会退出应用。请保持 WiFiSwitch 在菜单栏运行，它会持续读取当前 Wi‑Fi 名称并报告给助手。
- 从右键菜单“退出”后，后台助手仍在运行；但在会隐藏 SSID 的 macOS 版本上，重新打开 WiFiSwitch 前助手无法识别网络变化，也就不会自动匹配新 Wi‑Fi。

## 界面预览

> 以下界面截图（01–05、08–10）来自界面验收时的 DEBUG 预览模式（`WIFISWITCH_UI_PREVIEW=…`），其中 `HomeNet-5G`、`Studio-Printer`、`MyHomeWiFi` 等网络和地址均为示例数据，不会修改系统设置。编号 06–07 是实际生成的图标与菜单栏截图，编号 11 是 1.2.0 应用检测到旧版 1.1.0 助手时的真实升级提示。Release 构建不包含预览模式。

| 首次引导 | 状态面板 |
| --- | --- |
| ![首次引导](docs/screenshots/01-onboarding.png) | ![状态面板](docs/screenshots/02-dashboard.png) |
| 保存规则：DHCP | 保存规则：固定当前 IP |
| ![保存规则：DHCP](docs/screenshots/03-save-rule-dhcp.png) | ![保存规则：固定当前 IP](docs/screenshots/04-save-rule-static.png) |
| 删除规则确认 | 已连接但 macOS 隐藏名称（定位权限引导） |
| ![删除规则确认](docs/screenshots/05-delete-confirm.png) | ![定位权限引导](docs/screenshots/08-ssid-permission.png) |
| 手动新建规则（仍可使用固定 IP） | 未连接 Wi‑Fi 时也有“新建规则”入口 |
| ![手动新建规则](docs/screenshots/09-manual-rule.png) | ![未连接状态](docs/screenshots/10-disconnected.png) |

## 图标设计

新图标用三个元素表达“Wi‑Fi 记忆切换”：

- **Wi‑Fi 信号**：当前连接的网络。
- **开关轨道与绿色滑块**：自动切换并启用规则。
- **金黄色书签**（App 图标）：这个 Wi‑Fi 的上网方式已被记住。

菜单栏图标采用同样构图的单色模板（Wi‑Fi 信号 + 开关），会随系统菜单栏外观自动变成白色或深色；应用内左上角与安装引导页也同步使用新图标。

| App 图标 | 菜单栏图标（选中状态） |
| --- | --- |
| ![App 图标](docs/screenshots/06-app-icon.png) | ![菜单栏图标](docs/screenshots/07-menu-bar-icon.png) |

## 规则如何生效

规则以 SSID 为键，每个 Wi‑Fi 保存一条规则。菜单栏应用每 2 秒通过定位权限 + CoreWLAN 读取当前 Wi‑Fi 名称，并报告给后台助手；助手在同一队列中重新检查，并在以下时机应用规则：

- 首次识别到当前 Wi‑Fi（后台助手启动后第一次收到/观察到 SSID）；
- Mac 从睡眠唤醒后重新观察；
- 当前 SSID 切换到另一个 Wi‑Fi（应用向助手报告新的 SSID）；
- 手动保存或重新启用当前 Wi‑Fi 的规则时立即应用。

> **为什么需要保持 WiFiSwitch 运行？** macOS 14 起，命令行工具和后台进程在没有定位授权时读不到 SSID。因此由菜单栏应用读取 SSID 并报告给助手；每份报告 20 秒未刷新即失效，避免应用退出后用旧 SSID 误判网络。若系统仍允许 `networksetup` 直接读取 SSID，应用退出后助手仍可独立工作；否则请保持 WiFiSwitch 在菜单栏运行。

规则执行细节：

- **自动获取 IP（DHCP）** 对应 `networksetup -setdhcp <Wi‑Fi 服务>`，并把该服务的 DNS/搜索域恢复为自动（`-setdnsservers … Empty`、`-setsearchdomains … Empty`），由 DHCP 重新下发。
- **固定当前 IP** 对应 `networksetup -setmanual <Wi‑Fi 服务> <IP> <子网掩码> <路由器>`，接着用 `-setdnsservers` 写回保存的 DNS、用 `-setsearchdomains` 写回保存的搜索域。
- 如果当前 IPv4 配置（以及规则中记录的 DNS/搜索域）已经和规则一致，不会重复执行命令。
- 如果应用失败，会在仍连接该 SSID 时每 10 秒重试一次。
- 如果已经连接在同一个 SSID 上，之后手动修改了网络设置，助手**不会**反复覆盖；重新连接该 Wi‑Fi、保存规则或重新启用规则时会再次检查并应用。
- 启停或删除规则不会改变当前网络设置。没有规则或规则已停用的 SSID 不会被改动。
- 手动新建的规则只保存在本机；若保存时正好连着该 Wi‑Fi，且应用已经识别到它，规则会立即应用。同一个 SSID 已存在规则时，手动新建不会覆盖原规则，请先连接该 Wi‑Fi 修改，或删除旧规则后再新建。

### 固定 IP 会保存哪些配置？

保存“固定当前 IP”时，助手会记录当时这套正常上网的配置：

- IPv4 地址、子网掩码、路由器；
- 当前生效的 DNS 服务器（可能是 DHCP 下发，也可能是手动 DNS）；
- 当前生效的 DNS 搜索域。

DNS 和搜索域通过 `scutil --dns` 读取。`networksetup -getdnsservers` 在 DHCP 模式下通常返回“没有设置”，不能作为唯一来源——只调用 `networksetup -setmanual` 会让 macOS 丢掉 DHCP 下发的 DNS，表现为 IP 能通但域名无法解析。1.2.0 起这些字段会写入规则，并在下次连接时整体恢复。

> 1.1.0 及更早版本保存的固定 IP 规则没有 DNS 字段。1.2.0 会在下次连接该 Wi‑Fi 时从实时 DHCP 配置补全 DNS/搜索域并写回规则；如果升级时正好还停在旧规则造成的“无 DNS”固定状态，请先断开再重新连接一次该 Wi‑Fi。

只修改自动识别到的 Wi‑Fi 网络服务的 **IPv4、DNS 服务器和 DNS 搜索域**；不会修改代理、IPv6、其它网络服务，也不会管理 Wi‑Fi 密码或自动加入网络。

## 日常管理

在主面板中：

- **当前网络** 显示 SSID、网卡接口、当前 IP、子网掩码、路由器、DNS 和搜索域。没有定位授权时，SSID 会被 macOS 隐藏；卡片仍会显示“Wi‑Fi 已连接”和当前 IPv4 配置，不会误报为“未连接 Wi‑Fi”。
- 出现 **读取 Wi‑Fi 名称需要定位权限** 卡片时，点击按钮并在系统弹窗中允许 WiFiSwitch；如果之前拒绝过，按钮会打开“定位服务设置”。
- **已记住这个网络** 卡片显示当前 Wi‑Fi 的规则，并可切换开关或点击“修改规则”。
- **已记住的 Wi‑Fi** 列表列出全部规则：当前连接的网络会标有“当前”；每一行都可以启用/停用、删除，连接对应 Wi‑Fi 时可以编辑。标题右侧始终有 **新建规则**，即使未连接 Wi‑Fi 或当前名称读不到也能使用。
- 底部显示自动检查状态，以及后台助手的修复/卸载入口。

**新建规则** 编辑器可以手动输入 Wi‑Fi 名称（SSID），选择“自动获取 IP（DHCP）”或“固定当前 IP”；选择固定 IP 时需要填写 IPv4 地址、子网掩码（例如 255.255.255.0）和路由器。若当前连接已经取得有效 IPv4 配置，编辑器会预填这组地址，只需补全 SSID。手动创建的固定 IP 规则在连接该 Wi‑Fi 时会自动记录当时生效的 DNS 和搜索域；以后连接该 Wi‑Fi 并授予定位权限后，助手会自动识别并执行规则。

要更换某个 Wi‑Fi 的规则，需要先连接它，再点击主面板或列表中的“修改规则”。没有连接该 Wi‑Fi 时仍可启用、停用、删除，或先删除旧规则后用“新建规则”重新创建。

## 卸载与清理

在应用面板底部点击 **卸载后台助手**，或手动运行：

```bash
sudo bash "/Applications/WiFiSwitch.app/Contents/Resources/uninstall-helper.command"
```

默认卸载只移除后台助手和它的 LaunchDaemon，**保留已保存的规则**；重新安装助手后规则仍会生效。如需同时删除规则：

```bash
sudo bash "/Applications/WiFiSwitch.app/Contents/Resources/uninstall-helper.command" --purge-rules
```

最后把 `WiFiSwitch.app` 移到废纸篓即可。卸载助手不会改动当前 Wi‑Fi 的 IPv4 设置。

## 数据与文件位置

| 内容 | 位置 |
| --- | --- |
| 保存的规则（JSON，仅 root 可写；由助手管理） | `/Library/Application Support/WiFiSwitch/rules.json` |
| 后台助手程序 | `/Library/PrivilegedHelperTools/com.wifiswitch.helper` |
| LaunchDaemon 配置 | `/Library/LaunchDaemons/com.wifiswitch.helper.plist` |
| 后台助手日志 | `/var/log/wifiswitch-helper.log` |
| 应用及资源 | `WiFiSwitch.app/Contents/Resources/`（安装/卸载脚本、助手二进制、图标） |

常驻助手以 root 运行（`launchd` 系统服务，Mach 服务名 `com.wifiswitch.helper`）。菜单栏应用只通过 XPC 请求助手读取状态或修改规则，自身不直接执行网络设置命令。助手只接受来自 root 或当前控制台登录用户的 XPC 连接。SSID 由菜单栏应用在获得定位权限后读取并报告给助手；助手只保留最新报告 20 秒，过期后回退到 `networksetup -getairportnetwork` 的读取结果。

## 故障排查

### 安装后仍显示“尚未安装”或“无法连接”

```bash
sudo launchctl print system/com.wifiswitch.helper
sudo tail -n 80 /var/log/wifiswitch-helper.log
```

- 等待助手启动几秒，然后在应用里点击“我已安装，重新检查”或重新打开面板。
- 如果提示权限或启动失败，确认 WiFiSwitch.app 完整（包含 `Contents/Resources/wifiswitch-helper` 和 `install-helper.command`），再点击一次“安装后台助手”。

### 提示“后台助手需要更新”

- 这是升级时的正常提示（包括 1.1.0 → 1.2.0）；新版应用需要新版助手来支持手动新建规则、接收 SSID 报告，以及保存和恢复 DNS/搜索域。点击 **更新后台助手**，按提示输入管理员密码即可，已保存的规则会保留。
- 更新后应用会在 1–2 秒内自动重连；若没有恢复，请从菜单栏右键退出后重新打开 WiFiSwitch。

![后台助手需要更新](docs/screenshots/11-helper-update.png)

### 已连接 Wi‑Fi，但名称读不到 / 看不到创建按钮

- 新界面在“已记住的 Wi‑Fi”标题右侧始终显示 **新建规则**，即使未连接 Wi‑Fi 也能使用；已连接但读不到名称时，当前卡片会显示“Wi‑Fi 已连接”并列出 IP 配置，不再误报“未连接 Wi‑Fi”。
- 如果出现“读取 Wi‑Fi 名称需要定位权限”卡片，请点击 **允许读取 Wi‑Fi 名称** 并在系统弹窗中选择允许。如果之前拒绝过，点击 **打开定位服务设置**，在“系统设置 → 隐私与安全性 → 定位服务”中允许 WiFiSwitch，然后回到应用等待 1–2 秒。
- 确认 WiFiSwitch 正在菜单栏运行，并且只打开同一个位置的一份 App。定位授权后不要移动 App 或重新构建它；ad-hoc 签名变化会让 macOS 重新要求授权。
- 暂时不想授权定位时，也可以用 **新建规则** 手动输入 SSID 与 DHCP/固定 IP 配置；但要自动识别网络并在切换后执行，仍需要定位授权和 WiFiSwitch 运行。

### 保存固定 IP 后无法上网

- 1.2.0 起“固定当前 IP”会同时保存并恢复 DNS 和搜索域。如果规则是 1.1.0 或更早版本保存的旧固定规则（规则列表会显示“DNS 未记录”），请先更新助手，再断开并重新连接该 Wi‑Fi 一次，让新版助手从实时 DHCP 配置补全 DNS 后重新应用；也可以在连接后重新保存一次规则。
- 固定的 IP 必须属于当前 Wi‑Fi 的网段，且未被其它设备占用；路由器地址也必须正确。推荐在连接正常、刚通过 DHCP 获取到有效地址时立即保存“固定当前 IP”。
- 固定规则保存的是保存当时的 DNS 和搜索域；如果该网络之后更换了 DNS，请重新保存规则。
- 需要恢复自动获取时，连接该 Wi‑Fi 后把规则改成“自动获取 IP（DHCP）”并保存；这会同时把手动 DNS/搜索域恢复为自动，由 DHCP 重新下发。也可以在“系统设置 → 网络 → Wi‑Fi → 详细信息 → TCP/IP”里改为“使用 DHCP”。

### 规则没有自动执行

- 确认 WiFiSwitch 正在菜单栏运行，并已允许定位权限；如果刚升级，确认已点击过“更新后台助手”。仅退出应用时，在 macOS 隐藏 SSID 的机器上助手读不到网络名称。
- 确认当前连接的 Wi‑Fi 名称和规则完全一致，并且对应开关已启用。
- 查看日志里是否有应用记录或失败信息。常见原因是网络服务切换、连接过程中配置尚未就绪，或者固定配置与当前网络不匹配。
- 同一 SSID 下手动修改当前配置不会被反复覆盖，这是有意设计；重新连接、保存或重新启用规则后再试。

### 常驻助手没有启动

```bash
sudo launchctl print system/com.wifiswitch.helper
sudo launchctl kickstart -k system/com.wifiswitch.helper
tail -n 80 /var/log/wifiswitch-helper.log
```

## 从源码构建

需要 macOS 13+ 以及带 Swift 5.9+ 工具链的 Xcode Command Line Tools。项目无第三方依赖，命令行工具即可构建。

```bash
git clone https://github.com/sdricky-dev/WiFiSwitch.git
cd WiFiSwitch

./scripts/run-tests.sh   # 构建并运行离线自测，不改动系统网络
./scripts/build-app.sh   # 生成 dist/WiFiSwitch.app 和发布 zip
```

构建脚本使用工作区内的 SwiftPM/Clang 缓存，并自动对助手和 App 做本机 ad-hoc 签名。

- 离线自测：构建 `WiFiSwitchSelfTest` 后运行，当前 72 项全部通过。覆盖配置解析、IPv4/DNS 校验、`scutil --dns` 解析、DHCP/固定 IP 命令生成、规则引擎、重试、唤醒重置、原子存储、XPC 编解码、服务层逻辑、SSID 上报/过期/回退、DNS 自动补全与手动规则创建；测试中的系统命令由 mock 代替。
- 构建产物：`dist/WiFiSwitch.app` 与 `dist/WiFiSwitch-<版本>-macOS-<架构>.zip`。
- 重新生成图标（一般不需要）：`swift scripts/generate-icons.swift`。

### 项目结构

```text
Sources/
  WiFiSwitch/              菜单栏 App（SwiftUI + AppKit）
  WiFiSwitchCore/          数据模型、规则引擎、规则存储、networksetup/scutil 封装、XPC 协议
  WiFiSwitchHelper/        LaunchDaemon 后台助手运行时
  WiFiSwitchSelfTest/      无第三方依赖的自测程序
Resources/                 Info.plist、LaunchDaemon plist、安装/卸载脚本、图标
scripts/                   构建、自测、图标生成
docs/screenshots/          界面预览截图
dist/                      最终构建产物
```

调用关系：

```text
WiFiSwitch 菜单栏 App（定位权限 + CoreWLAN 读取 SSID，每 2 秒检查）
        │  XPC：reportSSID / saveCurrent / saveManual / setEnabled / delete
        ▼
com.wifiswitch.helper（root LaunchDaemon，每 2 秒 tick + 唤醒检查）
        ├── ReportedSSIDController（应用上报的 SSID，20 秒过期后回退）
        ├── RuleEngine / RuleStore（rules.json；固定 IP 含 DNS 与搜索域）
        └── NetworksetupWiFiController → networksetup（IPv4/DNS）+ scutil（读取解析器）
```

### 开发预览

没有安装后台助手时，可以用 DEBUG 预览模式查看完整界面。预览模式只对 Debug 构建生效，Release 构建会被编译排除：

```bash
swift build --disable-sandbox -Xswiftc -DDEBUG --product WiFiSwitch
WIFISWITCH_UI_PREVIEW=1 .build/debug/WiFiSwitch             # 已连接并已有规则
WIFISWITCH_UI_PREVIEW=permission .build/debug/WiFiSwitch    # 已连接但 SSID 被系统隐藏
WIFISWITCH_UI_PREVIEW=disconnected .build/debug/WiFiSwitch  # 未连接 Wi‑Fi
WIFISWITCH_UI_PREVIEW=onboarding .build/debug/WiFiSwitch    # 首次引导
```

预览中的保存、启用、删除等操作不会调用 XPC，也不会改动任何系统设置。

## 已知限制与说明

- 仅管理 IPv4、DNS 服务器和 DNS 搜索域；不管理代理、IPv6、Wi‑Fi 密码或是否自动加入网络。
- 仅管理自动识别到的单个 Wi‑Fi 网络服务（通常名为“Wi‑Fi”），不处理多张 Wi‑Fi 网卡或其它网络服务。
- 规则按 SSID 绑定，不区分 BSSID/接入点。同名 Wi‑Fi 若在不同地点使用不同网段，固定 IP 可能不适用。
- 固定 IP 规则保存的是保存当时的 DNS 和搜索域；该网络之后若更换 DNS，需要重新保存规则。切回 DHCP 规则时，本应用会清除之前写入的手动 DNS/搜索域，让 DHCP 重新下发。
- 在会隐藏 SSID 的 macOS 版本上，自动识别依赖“定位服务”权限，并且需要 WiFiSwitch 在菜单栏持续运行；该权限绑定 App 的签名与路径，移动 App 或重新构建（ad-hoc 签名变化）后可能需要重新授权。
- 当前发布包为 arm64 构建；在 Intel Mac 或其它架构上需用对应机器的工具链重新运行 `scripts/build-app.sh`。
- 本项目已通过 72 项离线自测及界面预览验收；实际安装助手、真实 Wi‑Fi 切换和不同 macOS 版本下的 `networksetup` 行为仍建议在目标 Mac 上验证后再依赖。使用固定 IP 前请确认地址、掩码、路由器和 DNS 配置正确。

## 许可证

本项目以 [MIT License](LICENSE) 发布。

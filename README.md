# PS效率助手（PSHelper）

让 **Mac 版 Photoshop** 用起来更像 Windows 版的一个后台小工具。

<img src="Resources/icon-1024.png" width="140" alt="icon">

## 功能

| 操作（Mac） | 效果 | 对应 Windows 操作 |
| --- | --- | --- |
| 按住 `Option`，右键按住 **左右**拖动 | 调画笔粗细 | `Alt` + 右键拖左右 |
| 按住 `Option`，右键按住 **上下**拖动 | 调画笔硬度 | `Alt` + 右键拖上下 |
| 按住 `Option`，轻点一下右键（不拖） | 照常弹出画笔预设窗口 | — |
| 按住 `Option` 连按两下 `I`（0.6 秒内） | 打开「图像大小」`⌥⌘I` | `Alt+I+I` |

- 只在 Photoshop 位于前台时生效，其他软件完全不受影响。
- 单独按一下 `⌥I` 不会有任何动作（Windows 上按一下 `Alt+I` 也只是展开菜单）。

## 为什么需要它

Windows 版 Photoshop 调画笔靠 `Alt` + 右键拖动；Mac 版对应的原生手势是 `Control + Option + 左键拖动`，很多从 Windows 转过来的人不习惯、也容易误触弹出画笔预设菜单。

Mac 的菜单栏也没有 Windows 那种「`Alt` + 首字母」逐层选菜单的能力，所以 `Alt+I+I` 在 Mac 上没有对应操作，只能靠 `⌥⌘I`。

这个工具常驻后台，做两件事：

1. 在 Photoshop 前台时，把「`Option` + 右键拖动」实时改写成「`Control + Option` + 左键拖动」；
2. 把「`Option` + `I` + `I`」改写成 `⌥⌘I`。

实现上是一个 ~200 行的 Swift 程序，用 `CGEventTap` 监听鼠标/键盘事件并改写后重新投递，不注入、不修改 Photoshop。

## 安装

需要 macOS 13+ 和 Xcode 命令行工具（`xcode-select --install`）。

```bash
git clone git@github.com:conan250/ps-efficiency-helper.git
cd ps-efficiency-helper

# 1)（可选但推荐）生成本地自签名证书，之后升级不用重新授权
./make-signing-cert.sh

# 2) 编译
./build.sh

# 3) 安装到 /Applications 并开启开机自启
./install.sh
```

安装后到 **系统设置 → 隐私与安全性 → 系统与 App 保护覆盖**（macOS 26 及更早版本叫「辅助功能」）里，把 **PS效率助手.app** 的开关打开。授权后 2 秒内自动生效，不用重启 Photoshop。

> 用 `make-signing-cert.sh` 生成的证书签名的 App，签名要求是「标识 + 证书」，重新编译替换后授权依然有效；如果跳过这一步用 ad-hoc 签名，每次更新都要重新授权。

## 卸载

```bash
launchctl bootout gui/$(id -u)/local.chen.pshelper
rm -rf "/Applications/PS效率助手.app" ~/Library/LaunchAgents/local.chen.pshelper.plist ~/Library/Logs/PSHelper.log
```

再到「系统与 App 保护覆盖」里选中 PS效率助手.app，点「−」移除记录。

## 文件说明

| 路径 | 说明 |
| --- | --- |
| `Source/PSHelper.swift` | 全部逻辑 |
| `Resources/Info.plist` | App 元信息（LSUIElement，无 Dock 图标） |
| `Resources/AppIcon.icns` | 图标 |
| `build.sh` / `install.sh` / `make-signing-cert.sh` | 编译 / 安装 / 证书脚本 |
| `使用说明.md` | 面向使用者的中文说明 |

日志：`~/Library/Logs/PSHelper.log`（每次拖动、每次触发图像大小都会记一行，方便排查）。

## 已知限制

- 只在 Photoshop（`com.adobe.Photoshop`）前台生效，其他 Adobe 软件不处理。
- 需要辅助功能（Accessibility）权限，因为要把改写后的键鼠事件投递回系统。
- 用本地证书签名，未经 Apple 公证，只适合自己编译自己用。

## License

MIT
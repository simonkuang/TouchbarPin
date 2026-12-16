# 贡献指南

欢迎提交可复现的问题和小范围改动。请使用项目名 **TouchBar Pin**，应用包和可执行文件名为 `TouchBarPin`。保持现有 bundle identifier `local.touchbarpin` 可沿用偏好和登录项。独立分发的分支应使用不同的标识，避免与原应用争用偏好。

## 开发与测试

请先阅读 [AGENTS.md](AGENTS.md)。在 macOS 上使用 Bash 和 Swift 编译器。默认测试只运行内存中的模拟设备，不会打开窗口或操作硬件。

```bash
./test.sh wake power override
./test.sh
bash build.sh
```

可选测试组为 `brightness`、`idle`、`override`、`power`、`wake`、`status`、`strategy`、`controls`、`failure`。传入未知组名时测试失败。构建只生成本地应用，不改动“应用程序”中的版本。

在有图形会话的 Mac 上，以下可选测试会打开和关闭测试窗口。默认停用守护，使用独立的可执行文件。不要在日常设备或 CI 上追加 `--live`，该选项会操作真实 Touch Bar。

```bash
mkdir -p build/tests
swiftc -import-objc-header Sources/TouchBarPin-Bridging.h \
  $(find Sources -name '*.swift' ! -name main.swift) \
  Tests/Window/main.swift -o build/tests/PinWindowTest
build/tests/PinWindowTest
```

只读诊断工具仅打印档位、电源和亮度摘要。请先检查输出再分享。

```bash
mkdir -p build
swiftc -import-objc-header Sources/TouchBarPin-Bridging.h \
  Sources/PanelController.swift Sources/TouchBar.swift Tools/probe.swift -o build/probe
build/probe
```

## 代码分工

| 文件 | 职责 |
| --- | --- |
| Sources/PanelController.swift | 独立的亮度、空闲、熄屏和唤醒决策 |
| Sources/Engine.swift | 轮询、睡眠通知、重连和状态采样 |
| Sources/TouchBar.swift | 私有框架适配、显示类型校验和背光服务 |
| Sources/IdleMonitor.swift | 取键鼠与 HID 空闲时间中的较小值 |
| Sources/EngineStatus.swift | 将调光档位和电源读数映射到界面状态 |
| Sources/AppDelegate.swift | 设置窗口、Dock 和菜单栏生命周期 |

私有框架的调用约定可能随系统版本变化。调光档位 1 通常为点亮、2 为调暗、4 为熄屏，0 也可能出现在正常点亮期间。保持常亮时优先检查背光电源。对熄屏后重新上电的情况，先在短时间内复查，再回到用户选择的轮询间隔。

## 提交前

1. 用最小回归测试说明修改。列出运行过的测试、未验证的机型和可能的兼容性影响。
2. 检查 `git diff --check` 和暂存内容。不要提交日志、签名材料、构建输出、个人路径或无关截图。
3. 对用户可见的变更写入 [CHANGELOG.md](CHANGELOG.md) 的“未发布”。引入上游代码时一并保留来源和许可。
4. 使用 [SECURITY.md](SECURITY.md) 的私下渠道报告敏感问题。提交前检查 Git 作者与提交者身份，公开记录可能包含电子邮箱。

## 打包检查

维护者可用 `python3 Tools/export_source.py` 在 `releases/` 生成白名单源码包和 SHA-256 文件。脚本读取工作区而非 Git 历史，新增文件需显式更新清单。解压到空目录后再次执行测试和构建，核对包内容和第三方声明。发布二进制前另行核对目标架构、最低系统版本、签名和公证情况。

# TouchBar Pin 维护约定

## 已发生的黑屏故障

早期在本机写入 `DisplayBrightnessAuto = NO` 后，Touch Bar 曾持续黑屏，单独写亮度或调用 `turnOn` 无法恢复。详见 README 的隐私与限制。私有框架行为可能随系统版本改变。

- 不要向 `DisplayBrightnessAuto` 写入任何值，也不要用切换系统自动亮度的方式尝试恢复。固定亮度通过临时写入实现。
- CoreBrightness 写入集中在 `Sources/TouchBar.swift`。连接和重连都要确认目标显示器 ID 有效且 `CBDisplayType == 3`。只写 `DisplayBrightness`，保持 `Commit: false`。诊断工具只读。
- 在保持常亮且未达到空闲超时时，按恢复档位、开启背光、应用亮度策略的顺序唤醒。最低亮度模式应保留高于下限的值。系统管理的策略不强制上电。
- 档位 0 也可能正常点亮，档位 1 也可能没有背光。优先复查 `backlight-dfr` 的 `CurrentPowerState`。不要仅凭 12 nits 或 API 返回成功判定电源状态。
- 保持重试有界。进入睡眠、切换用户、停用守护或重新达到空闲超时后，停止旧的唤醒请求。系统调暗可能在空闲第 60 秒覆盖熄屏请求，保留电源复查。

## 验证

先运行 `./test.sh wake power override`，再运行 `./test.sh`。通过模拟设备注入失败，避免在用户的日常设备上重放黑屏事故。修改私有 API 调用时还要人工核对实际写入目标、键和值，静态检查只能发现部分误改。

构建使用 `bash build.sh`。编译不会启动应用。实机验证使用正常的键鼠或 Touch Bar 输入，分别检查空闲熄屏后唤醒、系统睡眠后唤醒、60 至 75 秒是否重新点亮。区分模拟测试、编译结果和实际观察。

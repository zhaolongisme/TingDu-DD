# 听读（TingDu）

一个给 iPhone 用的本地 TXT 自动朗读 App：同一 Wi-Fi 下用电脑浏览器上传小说，App 自己解码、分章、分句，内置 Kokoro 离线神经网络语音自动读下去，并记住朗读位置，下次打开可以接着听。

当前已经实现：**内置 Kokoro 中文多音色（8 个）+ 系统语音兜底 + 局域网 Web 上传 + 断点续读 + 后台/锁屏播放**。

- 最低系统：iOS 17.0（iPhone 14 Pro Max 完全支持）
- 内置模型：Kokoro v1.0（`kokoro-multi-lang-v1_0`），中文音色编号 45–52（4 个女声、4 个男声）
- 当前 App 体积：约 388 MB（Release，Kokoro 资源约 346 MB；低于 10 GB 限制）
- Bundle ID：`com.zhaolong.reader`

---

## 1. 把这版装到 iPhone 上（免费 Apple ID 即可）

需要：这台 Mac、Xcode、一根能传数据的数据线、你的 iPhone 14 Pro Max。

1. 用数据线连接 iPhone 和 Mac，解锁手机，在手机上点“信任此电脑”。
2. 在 Mac 上打开工程：`TingDu/TingDu.xcodeproj`（直接双击即可）。
3. Xcode 顶部工具栏左边选择 scheme **TingDu**，右边的运行设备选择你的 iPhone（不是模拟器）。
4. 左侧点最上面的 **TingDu** 工程 → 中间选 **TARGETS → TingDu** → **Signing & Capabilities（签名与能力）**：
   - 勾选 **Automatically manage signing**；
   - **Team** 下拉选择你的 Personal Team（免费 Apple ID 对应的个人团队）。当前工程已在 `project.yml` 预置本机 Team `4CKH87BDBQ`；如果这里已经显示，可以跳过。
   - 如果下拉框里没有，先去 Xcode → Settings（设置）→ Accounts（账户）→ 用 Apple ID 登录。
   - 如果提示 Bundle ID 已被占用，把 **Bundle Identifier** 改成你自己的，比如 `com.你的名字.reader`。只改 App 的 TingDu target 即可。
5. 点左上角的 ▶（Run）按钮。第一次装到真机如果失败，按提示处理：
   - iPhone 需要开启 **开发者模式**：设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启手机；
   - 如果提示“不受信任的开发者”：手机设置 → 通用 → VPN 与设备管理 → 找到你的 Apple ID → 信任。
6. 装好后桌面上会出现 **听读**。Kokoro 模型和推理库已经随 App 一起打包，不需要再单独下载模型或配置服务器。

> 免费 Apple ID 签名的 App 有效期是 **7 天**。到期后打不开是正常的，连上 Mac 再点一次 ▶ 重新安装即可。付费开发者账号有效期一年。
>
> 工程已经生成好，**一般不需要再运行 xcodegen**。签名 Team 已经写入 `project.yml`，重新生成工程也不会丢；换到其他 Mac 或 Apple ID 时，把 `DEVELOPMENT_TEAM` 改成自己的 Team 再生成即可。

## 2. 在模拟器里跑（可选）

Xcode 里选一个 iPhone 模拟器（例如 iPhone 16 Pro Max），点 ▶。如果 Xcode 没有可用的 iOS 模拟器，到 Xcode → Settings → Components 下载一个 iOS Simulator 运行时。模拟器不用配签名。

---

## 3. 怎么用

### 3.1 上传小说

**方式 A：同一 Wi-Fi 下用电脑浏览器上传**

1. 手机和电脑连同一个 Wi-Fi（手机热点也可以）。
2. 打开 App → 点右上角 **电脑上传**。
3. 面板里会出现一个二维码和网址，例如 `http://192.168.1.23:8080`。保持 App 在前台、屏幕不熄灭。
   - 第一次使用时 iOS 可能弹出“本地网络”权限，点 **允许**。
4. 在电脑浏览器打开这个网址，把 `.txt` 文件拖进网页或点击选择文件。网页会显示上传进度。
5. 上传完成后，书会出现在 App 书架上；点面板右上角 **完成** 关闭即可。

限制：只接受 `.txt`，单个文件最大 100 MB。上传没有设置密码，只在你自己信任的 Wi-Fi 下使用。

**方式 B：文件 App / 隔空投送 / 电脑文件共享**

- App 内点 **从文件导入**，可从“文件”里多选 TXT。
- 在“文件”App 里长按 TXT → 共享 → 听读（或者从其他 App“用听读打开”）。
- 电脑用 Finder（访达）→ iPhone → 文件共享 → 听读，把 TXT 放进 `Books` 文件夹或 App 根目录。App 下次回到前台会自动收进书库。
- 也可以直接用数据线/iTunes/访达把 TXT 拷进 App 的 Documents 目录。

TXT 编码自动识别 UTF-8、带 BOM 的 UTF-16、GB18030 等常见中文编码；识别不了的，用电脑另存为 UTF-8 后再试。

### 3.2 朗读

- 点一本书进入阅读页，点底部 **开始朗读**。默认使用内置 Kokoro 语音（编号 47 的中文女声）。
- 会逐句高亮当前读到的文字，读完一页自动翻页，读完一章自动进下一章。
- 底部有上一章/下一章、上一页/下一页；右上角“目录”可跳章。
- 右上角“朗读设置”分两组：
  - **内置 Kokoro 语音**：有 8 个完全离线的中文音色（45–52：4 个女声、4 个男声）。App 启动时会在后台预加载模型；打开阅读页或切页时，会提前合成当前句，以缩短点击“开始朗读”后的等待。
  - **系统语音**：iPhone 自带的离线中文语音；如果手机里只显示一个，可以到设置 → 辅助功能 → 朗读内容 → 声音 → 中文里下载更多声音。
- 送去 Kokoro 合成前会先做文本清洗：≥2 个连续点号（`.` `．` `。` `·` `⋯` `…` 的混合串，包括被空白/零宽字符拆开的）折叠成一个 `……`；句首句尾点号和空白去掉；连续空白、全角空格压成一个普通空格；零宽字符（U+200B/200C/200D/FEFF）删除；连续装饰符号折叠/去掉；只有符号的括号组去掉。没有汉字/字母/数字的纯符号句不送模型，直接播约 300ms 静音后继续。**只作用于合成文本，原书文字、分句 NSRange、高亮和断点偏移都不变。**
- 每句提前合成并缓冲；单句失败先重试 1 次，仍失败就跳过该句并弹不打断的提示，继续下一句。只有连续 3 句失败，或同一句重试后仍失败且造成明显停顿时，才切到系统语音；提示文案会区分“已跳过一句”和“已切换为系统语音”。后台会提前缓存最多 3 句，并在无音频间隙用 `beginBackgroundTask` 保活；回到前台若 5 秒没有播放进展，会从当前句自动续播。
- 语速可调 0.5×–1.8×，音色和语速选择都会被记住。
- **断点续读**：进度按句保存。退出 App、划掉 App、重启手机后再打开这本书并点“开始朗读”，会从上次那一句附近继续。
- 锁屏/切到别的前台 App 时，开启了后台音频，朗读会继续；锁屏界面/控制中心有播放、暂停、上一章/下一章控制。
- 来电、Siri 等打断时会暂停，通话结束后按系统行为继续；拔耳机时也会暂停。

> Kokoro 在本机离线推理，不联网，也不需要服务器。若模型缺失，或连续合成失败达到降级条件，会自动改用系统语音朗读，并在阅读页顶部显示提示。系统语音音质和数量取决于手机里装了哪些系统声音；本版本没有音色克隆。

### 3.3 App 里的几个状态说明

- **未开始 · 共 N 章**：还没开始读。
- **第 x/N 章 · P%**：正在读或读过一部分。
- **已读完**：整本读完了，点“开始朗读”会从开头重新读。

---

## 4. 目录结构

```
TingDu/
├─ project.yml                 XcodeGen 工程配置
├─ TingDu.xcodeproj            Xcode 工程（可直接打开）
├─ LocalPackages/
│  └─ SherpaOnnx/              本地 iOS-only sherpa-onnx 2.0.4 封装
├─ TingDu/
│  ├─ TingDuApp.swift          入口
│  ├─ Models/
│  │  ├─ Book.swift            书籍、章节模型
│  │  └─ SpeechVoice.swift     系统/Kokoro 统一音色模型
│  ├─ Services/
│  │  ├─ TextCodec.swift       编码识别（UTF-8/UTF-16/GB18030）
│  │  ├─ NovelParser.swift     章节、分句、分页
│  │  ├─ BookStore.swift       书库与索引持久化
│  │  ├─ ReaderModel.swift     朗读状态机、后台控制、进度
│  │  ├─ KokoroSpeechEngine.swift  本地 Kokoro 推理
│  │  ├─ KokoroPlaybackController.swift  逐句预取、播放与暂停
│  │  ├─ LANAddress.swift      本机局域网 IP
│  │  ├─ LANHTTPServer.swift   内置上传网页和 HTTP 服务
│  │  └─ LANUploadModel.swift  上传面板的状态
│  ├─ Views/                   书架、阅读页、目录、声音、上传面板
│  └─ Resources/
│     ├─ Kokoro/               Kokoro v1.0 模型、音色与词典（约 346 MB）
│     ├─ Assets.xcassets       图标、颜色
│     └─ Info.plist
├─ TingDuTests/                单元测试（编码、解析、分页、书库、Kokoro、清洗/重试降级、朗读状态）
├─ TingDuUITests/              端到端 UI 测试（上传→朗读→续读/后台/持续朗读/长按/设置）
├─ Samples/听读测试样章.txt     用于测试的中文样章
├─ Tools/make_icon.py          图标生成脚本
└─ README.md
```

---

## 5. 开发/验证命令

```bash
cd TingDu
xcodegen generate

# 编译 App 到通用 iOS 设备（不签名）
xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

# 编译 Release（不签名，查看实际体积）
xcodebuild -project TingDu.xcodeproj -scheme TingDu -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedDataRelease \
  CODE_SIGNING_ALLOWED=NO build

# 给模拟器编译所有测试
xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build-for-testing

# 如果已经有 iOS 模拟器，跑单元测试 / UI 测试
xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max' \
  -only-testing:TingDuTests test

xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max' \
  -only-testing:TingDuUITests test
```

当前验证状态：

- 通用 iOS 设备编译：通过；Release 设备 App 约 388 MB（其中 Kokoro 资源约 346 MB，model.onnx 约 310 MB），远低于 10 GB。
- 编码/章节/分句/分页逻辑：在 macOS 上用独立测试程序跑过（覆盖 UTF-8、UTF-16、GB18030、章节识别、分句、分页）。
- 局域网 HTTP 服务：在 macOS 上实测过 `GET /` 和 `PUT /upload`（成功、中文文件名、非 TXT 拒绝）。
- Kokoro 离线合成：在 iOS 模拟器上实际加载随 App 打包的 v1.0 模型并合成 24000 Hz 音频；`KokoroSpeechEngineTests` 的 10 项单元测试与 `KokoroPlaybackControllerTests` 的 3 项 mock 测试覆盖资源文件、8 个中文音色、离线合成、纯符号静音、标点清洗、验收文本逐句真实合成、WAV 校验/归一化/尾部静音、重采样，以及“重试一次 → 跳过该句 → 连续 3 句或明显停顿才降级”。
- iOS 模拟器测试（iPhone 14 Pro Max / iOS 27.3）：单元测试 **31/31** 通过（含 Kokoro 10 项、重试/降级 3 项、打断/恢复与耳机拔出 2 项）；UI 测试 **6/6** 通过（长按 30 秒后进度继续、75 秒持续朗读、后台 4 秒进度继续、中断重启续读、上传→开始朗读、朗读中切音色/语速）。最终日志：`/tmp/tingdu-longplay-unit6.log`、`/tmp/tingdu-longplay-ui-final.log`。
- 真机（iPhone 14 Pro Max / iOS 27.2）：旧版真机自动化测试 19 单元/3 UI 通过；本轮修复版 Release（约 388 MB）已重新签名、安装并在 20:03 启动成功。为尝试真机 UI 自动化曾重装 Debug 测试宿主，最终已于 20:10 重新安装同一个 Release 包并启动成功；本轮真机 UI 自动化因设备锁定/自动化模式超时未完成（`Timed out while enabling automation mode`），以模拟器自动化和真机 Release 启动验证为准。本轮的 10 分钟锁屏 / 3 分钟切后台 / 10 分钟连续朗读仍需按第 8 节人工验收；若锁屏断流，请记录时间点并抓取 `PlaybackLog`。

---

## 6. 已知限制 / 注意点

1. Kokoro 目前内置 `kokoro-multi-lang-v1_0`（53 个音色，界面提供其中 8 个中文音色：45–52），不是任意音色克隆；App 启动时会预加载模型，打开阅读页会提前合成当前句，但长句仍可能等待。模型缺失或加载失败时会自动回退到系统 TTS。
2. App 体积约 388 MB（Release，其中 Kokoro 资源约 346 MB，model.onnx 约 310 MB）。这远低于 10 GB，但以后升级更大的语音模型时会明显增加体积。
3. 局域网上传面板没有密码，只适合在信任的家庭/个人 Wi-Fi 下使用。
4. 只支持 TXT（UTF-8/UTF-16/GB18030 等），不支持 EPUB/PDF/在线书源。
5. 朗读时页面是手动滚动的，句子高亮会更新，但页面不会自动跟随滚动；一页 280 个字左右，在 iPhone 14 Pro Max 上通常不需要滚。
6. 免费 Apple ID 安装的 App 每 7 天需要重新签名一次。
7. 模拟器已自动验证后台 4 秒进度继续、长按 30 秒、持续朗读等场景；真机上的 10 分钟锁屏、3 分钟切后台、来电/Siri 打断与耳机拔插仍需人工确认。若真机锁屏断流，请记录时间点并抓取 `PlaybackLog`。

---

## 7. 已完成与下一步

**已完成：Kokoro 本地多音色（v1.0）与朗读稳定性修复**

- 引入 sherpa-onnx 2.0.4 官方 Swift 封装，作为本地 iOS-only Swift Package（`LocalPackages/SherpaOnnx`）接入工程；
- 打包 `kokoro-multi-lang-v1_0`（界面展示 8 个中文音色，默认 47），并保留系统语音作为兜底；
- 真机反馈后：回退到 v1.0 模型（解决 v1.1 int8 的明显杂音），按用户要求把推理线程从 1 调整为 4（官方推荐 4 线程），并保持 WAV 转码移出主线程；新增启动预加载共享引擎、当前句预热与缓存、去掉逐句更新正在播放信息、进度写盘限流至每 2 秒一次；同一句的模拟器合成耗时为 1/2/4 线程分别 3.576s / 2.121s / 1.458s（音频长 3.186s），用于验证 4 线程能缩短句间预取等待；
- 标点清洗：Kokoro 合成前把连续点号折叠为单个 `……`，按第 3.2 节规则清洗空白/零宽/装饰符号/空括号组；纯符号句返回约 300ms 静音、不调用模型。只影响送入合成的文本，页面原文、分句范围、高亮和断点偏移不变；
- 播放可靠性：单句失败重试 1 次，再失败则跳过并显示非打断提示；连续 3 句失败或同一句重试造成明显停顿才切系统语音；每次合成失败后丢弃并重建引擎；
- 音频质量：每句统一 24 kHz、峰值归一化到约 0.9、5ms 淡入淡出、尾部追加 150ms 静音，并校验 WAV 头；
- 后台与看护：合成任务使用 `.userInitiated` 并提前缓存 3 句，每句合成用 `beginBackgroundTask` 包住；回前台、媒体服务重置后自动检查并续播；`PlaybackLog` 记录后台进出、句子起止、间隙、自动续播次数；
- 设置页优化：系统语音列表和 Kokoro 可用性改为缓存，`VoiceSettingsView` 只持有快照、不再订阅逐句进度；打开设置、滚动选择音色的开销显著降低；
- 回归：模拟器单元测试 **31/31** 与 UI 测试 **6/6** 通过（含验收文本逐句真实合成、长按 30 秒、75 秒持续朗读、后台续播、朗读中切换音色）。

**下一步**

1. 最新修复版 Release 已安装到真机并启动（约 388 MB）；请按第 8 节复测长点号验收文本、10 分钟锁屏、3 分钟切后台、10 分钟连续朗读和朗读中操作设置页。
2. 若仍出现锁屏/后台断流，先在真机上复现并抓取 `PlaybackLog`（重点看 `kokoro.bgTask.expired`、`watchdog.autoResume`、`sentence.start gapMs`），再据此定位；不要仅凭推断继续改。
3. 后续可选：≥3 个连续 ASCII 句点视为句末（用户任务中的可选项，本轮为不改变高亮与偏移未启用）、上传访问码、自动滚动、书签/搜索等阅读功能。

这一版已经可以完整地导入、分章、断点续读，并用 Kokoro 或系统语音离线朗读。

---

## 8. 真机验收清单（首次安装后逐项确认）

真机已连接、已签名安装（iPhone 14 Pro Max / iOS 27.2），模拟器自动化测试已通过；下面这些是仍需人在设备上确认的项目。按顺序过一遍，不通过的项记下现象（最好截屏/录屏）：

**基础流程**

- [ ] App 启动正常，书架为空时显示上传引导。
- [ ] 用“文件”App 导入一个 UTF-8 中文 TXT 成功；可用项目里的 `Samples/听读测试样章.txt`。
- [ ] 书架点“电脑上传”，电脑在同一个 Wi-Fi 下打开页面并上传 TXT 成功。
- [ ] 阅读页点“开始朗读”，默认 Kokoro 47（中文女声）能出声。
- [ ] 朗读设置里 8 个 Kokoro 中文音色可以切换，名称和实际声音会变化；系统语音也能正常切换。
- [ ] 用验收文本 `[啊]................吖。吖。......吖..........吖............吖。正常一句话。………………后面还有一句。` 朗读，正常句子仍是 Kokoro 声音，不出现“没有生成音频”或突然切到系统语音；长点号/纯符号句没有怪声，页面原文和断点位置不变。
- [ ] 朗读过程中打开“朗读设置”并上下滚动、切换音色，界面不卡顿。
- [ ] 语速 0.5×–1.8× 生效；切换音色/语速后能继续朗读。
- [ ] 暂停后继续，位置仍在当前句附近。

**断点与后台**

- [ ] 读到一半强制划掉 App，重新打开同一本书并开始朗读，能从上次那一句附近继续。
- [ ] 锁屏后连续播放 10 分钟不断流；中途解锁立即有声音；锁屏界面/控制中心能暂停、继续、上一章、下一章。
- [ ] 切到其他 App 3 分钟后回来能继续，朗读进度没有卡死。
- [ ] 来电/Siri 打断后暂停；结束后能继续（若系统没有自动恢复，回到 App 点播放能接上）。
- [ ] 拔耳机/断开蓝牙后暂停。

**稳定性与性能**

- [ ] 导入 5 MB 以上中文 TXT 成功，章节识别正常。
- [ ] 连续朗读 10 分钟不崩溃、无明显卡顿。
- [ ] 朗读时在正文上长按 30 秒后松手，朗读和进度能继续（模拟器已有自动回归，真机再确认一次）。
- [ ] 朗读时操作阅读页、切页、切后台均流畅，手机没有明显发热（本次修复复测）。
- [ ] Kokoro v1.0 音色已恢复，v1.1 的明显杂音应消失；若仍觉得生硬，记录更合适的音色编号或系统语音。
- [ ] 确认从启动 App、打开阅读页到点击“开始朗读”的等待时间已明显缩短（本次修复重点）。
- [ ] 关闭 Wi-Fi 后 Kokoro 仍能离线朗读。

把未通过的项、手机型号和 iOS 版本一起反馈，我就可以继续定位；如果全部通过，这个项目就算完成真机验收。

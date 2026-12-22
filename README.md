# 听读（TingDu）

听读是一款为 iPhone 打造的**离线 TXT 小说朗读 App**。把 TXT 小说导入手机，它会自动识别编码、分章、分句并逐句朗读；内置 Kokoro 本地神经网络语音，朗读不需要联网，也不需要账号或外部服务器，还会记住你读到的位置。

> 本仓库提供完整的 Xcode 工程源码，未上架 App Store，也不包含可直接安装的 IPA。安装到 iPhone 需要一台 Mac 和 Xcode，步骤见[安装到 iPhone](#安装到-iphone)。

## 功能特性

- **离线神经网络语音**：内置 Kokoro v1.0，提供 8 个中文音色，全部在手机本地合成。
- **系统语音兜底**：也可以选择 iPhone 自带的离线中文语音；本地模型不可用或连续合成失败时，会自动改用系统语音并给出提示。
- **多种导入方式**：支持同一 Wi-Fi 下用电脑浏览器上传，也支持“文件”App、隔空投送和访达文件共享。
- **自动解析**：识别 UTF-8、UTF-16、GB18030 等常见编码，自动整理章节，按句、按页拆分。
- **逐句高亮**：朗读时高亮当前句子，读完一页自动翻页，读完一章自动进入下一章。
- **断点续读**：朗读进度按句保存，退出或重启 App 后仍可从上次位置继续。
- **后台与锁屏播放**：锁屏、切到其他 App 时可以继续朗读，并可在锁屏界面或控制中心暂停、继续和切换章节。
- **打断处理**：来电、Siri 或耳机断开时暂停，结束后可从当前句附近继续播放。
- **可调语速和音色**：语速 0.5×–1.8×，音色与语速选择会被记住。
- **离线、本机优先**：无账号、无广告、无统计上报；模型、书籍和朗读进度都在手机上。

## 应用信息

| 项目 | 说明 |
| --- | --- |
| 系统要求 | iOS 17.0 或更高，仅 iPhone、竖屏 |
| 内置模型 | Kokoro v1.0（`kokoro-multi-lang-v1_0`） |
| 内置中文音色 | 8 个（编号 45–52，4 个女声、4 个男声） |
| 默认音色 | 晓晓（47，中文女声） |
| 语速范围 | 0.5×–1.8× |
| App 体积 | 约 388 MB（Release 版，含约 346 MB Kokoro 资源） |
| 联网情况 | 导入后的朗读全程离线；“电脑上传”仅使用本地 Wi-Fi |
| 数据 | 书籍、进度和设置保存在本机，不收集或上传个人信息 |

---

## 安装到 iPhone

### 准备

- 一台 Mac，已安装 Xcode 及 iOS SDK
- 一根能传数据的 Lightning 数据线
- 你的 iPhone（已在 iPhone 14 Pro Max / iOS 27.2 上验证）
- 一个 Apple ID；免费个人团队即可，不需要付费开发者账号

### 1. 获取完整源码

模型和推理框架使用 Git LFS 保存。请先安装 Git LFS，再克隆仓库并拉取资源：

```bash
git lfs install
git clone https://github.com/zhaolongisme/TingDu-DD.git
cd TingDu-DD
git lfs pull
open TingDu.xcodeproj
```

模型、音色库和 xcframework 都通过 Git LFS 管理；**直接下载 ZIP 包不会自动获取这些大文件**，会导致模型或编译依赖缺失。

### 2. 连接 iPhone

用数据线连接 iPhone 和 Mac，解锁手机，在手机上点“信任此电脑”。

### 3. 在 Xcode 中配置签名

1. 打开工程后，在顶部工具栏左侧选择 scheme **TingDu**，右侧运行设备选择你的 iPhone，而不是模拟器。
2. 在左侧点最上面的 **TingDu** 工程，进入 **TARGETS → TingDu → Signing & Capabilities**。
3. 勾选 **Automatically manage signing**。
4. 在 **Team** 中选择你自己的 Personal Team。
   - 工程里可能保留了原开发者的 Team 设置，必须改成你自己的，否则无法签名。
   - 下拉框里没有可选团队时，先到 **Xcode → Settings → Accounts** 登录你的 Apple ID。
5. 如果提示 Bundle Identifier 已被占用，把 TingDu target 的 **Bundle Identifier** 改成你自己的唯一值，例如 `com.yourname.reader`。只改 App 的 TingDu target 即可，测试 target 不影响安装。

### 4. 运行到手机

点左上角 ▶（Run）按钮。首次真机安装可能需要：

- 在 iPhone 上开启**开发者模式**：设置 → 隐私与安全性 → 开发者模式 → 打开 → 重启手机；
- 如果提示“不受信任的开发者”，到手机设置 → 通用 → VPN 与设备管理，找到你的 Apple ID 并点“信任”。

安装完成后，桌面上会出现 **听读**。模型、音色和推理库都已经包含在 App 中，不需要另外下载模型或配置服务器。

> 免费 Apple ID 签名的 App 有效期为 **7 天**，到期后需要连上 Mac，在 Xcode 里再点一次 ▶ 重新安装。付费开发者账号的有效期更长。

工程文件已经生成好，正常安装不需要运行 XcodeGen；只有修改了 `project.yml` 才需要执行 `xcodegen generate`。

### 在模拟器中运行（可选）

在 Xcode 里选择一个 iPhone 模拟器，点 ▶ 即可，不需要配置签名。如果 Xcode 提示没有可用的 iOS 模拟器，到 **Xcode → Settings → Components** 下载一个 iOS Simulator 运行时。

---

## 使用指南

### 1. 导入 TXT 小说

#### 方式 A：同一 Wi-Fi 下用电脑浏览器上传

1. 让 iPhone 和电脑连接同一个 Wi-Fi；手机热点也可以。
2. 打开 **听读**，点右上角的**电脑上传**。
3. 面板中会显示一个二维码和网址，例如 `http://192.168.1.23:8080`。上传期间请保持 App 在前台、屏幕不熄灭。
4. 如果 iOS 第一次弹出“本地网络”权限提示，请点**允许**。
5. 在电脑浏览器打开面板上的网址，把 `.txt` 文件拖进页面，或点击选择文件。页面会显示上传进度。
6. 上传完成后，书会自动出现在 App 书架上。点面板右上角的**完成**关闭即可。

说明：

- 只接受 `.txt` 文件，单个文件最大 **100 MB**。
- 电脑上传页面没有访问密码，只适合在你信任的 Wi-Fi 下使用。
- 上传服务只在“电脑上传”面板打开期间运行，关闭面板后停止。

#### 方式 B：文件 App、隔空投送或访达

- 在 App 内点**从文件导入**，可以从“文件”App 中选择一个或多个 TXT。
- 在“文件”App 里长按 TXT，选择共享 → 听读；也可以在其他 App 中选择“用听读打开”。
- 用 Finder（访达）→ iPhone → 文件共享 → 听读，把 TXT 放进 `Books` 文件夹或 App 根目录，下一次回到 App 时会自动收进书库。

TXT 编码会自动识别 UTF-8、带 BOM 的 UTF-16、GB18030 等常见格式。如果出现乱码或无法导入，请用电脑把文件另存为 UTF-8 后再试。

### 2. 开始朗读

- 在书架点开一本书，进入阅读页，点底部的**开始朗读**。
- 朗读时当前句子会高亮显示；读完一页自动翻页，读完一章自动进入下一章。
- 底部可以暂停/继续、切换上一章/下一章、上一页/下一页；顶部右侧可以打开**目录**和**朗读设置**。
- 阅读页的正文可以手动滚动；右上角“目录”可以跳转到任意章节。
- 在书架上向左滑动一本书并点“删除”，会同时删除书籍文件和朗读进度，删除后无法恢复。

书架上的进度状态：

- **未开始 · 共 N 章**：还没有开始读。
- **第 x/N 章 · P%**：正在读或读过一部分。
- **已读完**：整本书已读完；再次点“开始朗读”会从开头重读。

### 3. 选择音色和语速

在阅读页右上角打开**朗读设置**，可以切换本地 Kokoro 音色、系统语音和语速。

内置 Kokoro 中文音色：

| 编号 | 音色 | 类型 |
| --- | --- | --- |
| 45 | 小北 | 中文女声 |
| 46 | 小妮 | 中文女声 |
| 47 | 晓晓 | 中文女声（默认） |
| 48 | 小艺 | 中文女声 |
| 49 | 云健 | 中文男声 |
| 50 | 云希 | 中文男声 |
| 51 | 云夏 | 中文男声 |
| 52 | 云扬 | 中文男声 |

- 这些音色由 Kokoro 模型在手机本地合成，不需要联网。
- 系统语音使用 iPhone 自带的离线语音。如果系统语音列表只有一个中文声音，可以到**设置 → 辅助功能 → 朗读内容 → 声音 → 中文**下载更多。
- 语速范围是 0.5×–1.8×，默认 1.0×。调整语速或切换音色后会从当前句附近重新开始朗读。
- 音色和语速选择会被记住，下次打开继续使用。

### 4. 断点续读、锁屏和后台播放

- 朗读进度按句保存。退出 App、划掉 App、重启手机后再打开同一本书并点“开始朗读”，会从上次那一句附近继续。
- 朗读时锁屏或切到其他 App，音频会继续播放；锁屏界面和控制中心提供播放、暂停、上一章、下一章控制。
- 来电、Siri 等打断时朗读会暂停，结束后通常会自动继续；如果没有恢复，回到 App 点一次播放即可从当前句附近接着读。
- 拔掉耳机或断开蓝牙时朗读会暂停，避免突然外放。

### 5. 朗读文本的处理规则

为了得到更自然的语音，同时不改变书页上的原文，送去 Kokoro 前会先清洗文本：

- 连续两个及以上的点号会被合并成一个省略号 `……`。这些点号包括 `.`、`．`、`。`、`·`、`⋯`、`…` 及其混合串，也包括中间被空格或零宽字符隔开的情况。
- 句首、句尾多余的点号会去掉；连续空白和全角空格会合并成一个普通空格；零宽字符会被删除。
- 连续的装饰符号会被整理，只有符号的括号组会被去掉。
- 清洗后不含汉字、字母或数字的纯符号句不会送入模型，而是播放约 0.3 秒静音后继续。
- 这些处理只影响送入语音引擎的文本，**不会改动书页原文、分句、高亮范围和断点位置**。

合成和播放采用逐句预取：App 会提前准备后面的句子，尽量让朗读连续。某一句合成失败时会先自动重试一次；仍然失败就跳过该句并显示一条不打断朗读的提示，继续下一句。只有连续三句失败，或同一句失败造成明显停顿时，才会切换到系统语音兜底，并在页面上提示切换原因。

---

## 常见问题

### 电脑打不开“电脑上传”的页面

- 确认 iPhone 和电脑连接的是同一个 Wi-Fi，且该 Wi-Fi 没有开启客户端隔离（访客网络常见）。
- 确认 App 停留在“电脑上传”面板，屏幕没有熄灭。
- 在 iPhone 的**设置 → 隐私与安全性 → 本地网络**中确认“听读”的权限已打开。
- 面板显示多个地址时，可以尝试“其他可用地址”里的那一个，或点刷新地址。
- 仍然无法上传时，可以先通过“文件”App 或隔空投送导入。

### 为什么点“开始朗读”后要等一会儿

Kokoro 是运行在手机本地的神经网络模型。App 启动时会在后台预加载模型，打开阅读页后又会提前合成当前句，所以通常在几秒内就会开始发声；首次冷启动、刚切换音色或遇到很长的句子时等待会更久一些。后续句子会边播边提前准备。

### 手机发热或耗电较快

本地神经网络合成比 iPhone 自带的系统语音更耗电，长时间朗读可能让手机温度升高。如果对续航或温度比较敏感，可以在**朗读设置**里改用系统语音，或者适当降低屏幕常亮时间。

### 为什么系统语音只有一个

iOS 只显示已经下载到手机上的系统声音。到**设置 → 辅助功能 → 朗读内容 → 声音 → 中文**下载更多语音后，重新打开 App 的朗读设置即可看到。

### App 提示“不受信任的开发者”

这是首次用自己的 Apple ID 安装时 iOS 的安全提示。到手机**设置 → 通用 → VPN 与设备管理**，找到对应的开发者并点“信任”，然后回到桌面打开 App。

### 为什么 7 天后 App 打不开了

免费 Apple ID 签名的 App 有效期是 7 天。这是苹果对免费签名的限制，不是 App 故障；连上 Mac，在 Xcode 里重新运行一次即可。如果希望长期使用，可以考虑加入 Apple Developer Program 后重新签名。

### TXT 导入后乱码或失败

把 TXT 另存为 UTF-8 编码后再导入，并确认文件扩展名是 `.txt`、大小不超过 100 MB。部分带有特殊格式或加密的 TXT 可能无法识别。

### 朗读时锁屏或切到其他 App，为什么会暂停

- 开始朗读之后，App 才会在后台继续播放；请先在阅读页点“开始朗读”，再锁屏或切换 App。
- 来电、Siri、拔耳机、断开蓝牙会主动暂停播放，这是正常的打断保护。
- 如果系统因来电或其他原因中断了播放，回到 App 点一次播放即可从当前句附近继续。

### 能离线使用吗？会上传我的书吗

可以。导入后的朗读、音色和设置全部在本机运行，不需要联网；书籍正文不会上传到任何外部服务器。“电脑上传”只是在本地 Wi-Fi 中把文件从电脑传进手机。

---

## 已知限制

1. 只支持 TXT 文本，不支持 EPUB、PDF、MOBI 或在线书源。
2. Kokoro 模型本身包含 53 个音色，界面提供其中 8 个中文音色；暂不支持音色克隆或导入自定义模型。
3. 本地 Kokoro 合成会占用 CPU，长时间使用会比系统语音更耗电、更容易发热；可随时切换到系统语音。
4. “电脑上传”没有密码或账号保护，请只在信任的家庭或个人 Wi-Fi 中使用。
5. 阅读页正文需要手动滚动；高亮会随朗读更新，但页面不会自动滚动。
6. 仅支持 iPhone 竖屏和 iOS 17.0 及以上系统。
7. 没有云同步：重新安装 App 会清除本机的书架和进度；卸载前请自行保留原始 TXT 文件。
8. 仓库不提供预编译 IPA；用免费 Apple ID 安装的 App 需要每 7 天重新签名。

---

## 开发与测试

### 技术栈

- SwiftUI、Combine
- AVFoundation：系统语音、音频会话、远程控制与“正在播放”信息
- Network.framework：局域网上传服务
- sherpa-onnx 2.0.4 + ONNX Runtime：设备端 Kokoro 推理
- Kokoro v1.0：中文语音合成模型

### 目录结构

```text
TingDu/
├── project.yml                         XcodeGen 工程配置
├── TingDu.xcodeproj/                   Xcode 工程（可直接打开）
├── LocalPackages/
│   └── SherpaOnnx/                     本地 iOS-only sherpa-onnx 2.0.4 封装
├── TingDu/
│   ├── TingDuApp.swift                 入口
│   ├── Models/
│   │   ├── Book.swift                  书籍与章节模型
│   │   └── SpeechVoice.swift           系统 / Kokoro 统一音色模型
│   ├── Services/
│   │   ├── TextCodec.swift             TXT 编码识别
│   │   ├── NovelParser.swift           章节、分句、分页
│   │   ├── BookStore.swift             书库与索引持久化
│   │   ├── ReaderModel.swift           朗读状态机、进度、后台与系统打断
│   │   ├── KokoroSpeechEngine.swift    Kokoro 推理、文本清洗与音频处理
│   │   ├── KokoroPlaybackController.swift  逐句预取、播放、重试与降级
│   │   ├── LANAddress.swift            本机局域网 IP
│   │   ├── LANHTTPServer.swift         内置上传网页与 HTTP 服务
│   │   └── LANUploadModel.swift        上传面板状态
│   ├── Views/                          书架、阅读页、目录、朗读设置、上传面板
│   └── Resources/
│       ├── Kokoro/                     模型、音色库与词典（Git LFS）
│       ├── Assets.xcassets/            App 图标与主题色
│       └── Info.plist
├── TingDuTests/                        单元测试
├── TingDuUITests/                      端到端 UI 测试
├── Samples/                            测试用中文样章
├── Tools/                              图标生成等脚本
└── README.md
```

### 构建与测试命令

以下命令在仓库根目录（`TingDu-DD/`）执行，模拟器名称请换成你本机已有的设备。

```bash
# 仅在修改了 project.yml 后需要重新生成工程
xcodegen generate

# 编译 App 到通用 iOS 设备（不签名）
xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

# 编译 Release（不签名，用于查看实际体积）
xcodebuild -project TingDu.xcodeproj -scheme TingDu -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedDataRelease \
  CODE_SIGNING_ALLOWED=NO build

# 运行单元测试
xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max' \
  -only-testing:TingDuTests test

# 运行 UI 测试
xcodebuild -project TingDu.xcodeproj -scheme TingDu \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max' \
  -only-testing:TingDuUITests test
```

工程目前包含 31 个单元测试和 6 个端到端 UI 测试，覆盖编码识别、章节与分句、书库持久化、Kokoro 离线合成、文本清洗、音频格式与归一化、失败重试/跳过/降级、系统打断与耳机断开、断点续读、后台续播，以及朗读中切换音色与语速等场景。

### 相关资源

- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)
- [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M)
- 第三方许可文本保存在 `TingDu/Resources/Kokoro/LICENSE` 和 `LocalPackages/SherpaOnnx/LICENSE-sherpa-onnx.txt`。

---

## 反馈与交流

如果使用中遇到问题，欢迎到 [GitHub Issues](https://github.com/zhaolongisme/TingDu-DD/issues) 反馈。提交问题时请尽量附上：

- iPhone 型号和 iOS 版本
- 问题复现步骤
- 相关页面截图或录屏
- 如果是导入问题，请说明 TXT 的编码和大致内容格式

如果你喜欢这个项目，欢迎点一个 Star。

## 许可证

本项目代码采用 **MIT License**，详见根目录 [LICENSE](LICENSE)。你可以自由使用、修改和分发本项目代码（包括用于商业项目或闭源项目），但需保留原始版权声明和许可声明。

第三方模型、推理框架与依赖库的版权和许可归各自作者所有，不适用上述 MIT 许可；相关许可文本见对应目录，例如 `TingDu/Resources/Kokoro/LICENSE`、`LocalPackages/SherpaOnnx/LICENSE-sherpa-onnx.txt`。

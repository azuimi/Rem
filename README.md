<div align="center">

<img src="docs/images/icon.png" width="128" alt="Rem">

# Rem

**选中英文，按一下 ⌘D。**
单词查本地词典，句子交给 DeepSeek，整篇论文翻成双语 PDF。

原生 macOS 菜单栏应用 · 常驻内存约 15 MB · 按下快捷键后 0.1 秒内弹窗，首字 0.2–0.5 秒

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.10-F05138?logo=swift&logoColor=white)
![Apple silicon & Intel](https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-universal-6E56CF)
![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL--3.0-blue)

[下载最新版](https://github.com/azuimi/Rem/releases/latest) · [从源码构建](#从源码构建) · [架构](#架构)

</div>

---

## 它解决什么问题

读英文论文时，在浏览器（尤其是 Edge）里打开 PDF，选中一段话复制出来，得到的其实是这样的文字：

```
The rising cost of computational and engineering expen⏎
ditures associated with training massive Deep Neural Net⏎
works (DNN) models has reached unprecedented levels⏎
[17,53,55,56]. …
```

每行都硬换行，**行尾的连字符被删掉了**（`expen⏎ditures`、`Net⏎works`），中间还夹着引用编号。常见的划词翻译工具直接把这样的文字送去翻译，结果自然不理想。

Rem 在翻译前先把文字修好：合并断行、查词典决定被拆开的单词要不要拼回去、去掉引用编号。断词规则在 74 篇论文、3.2 万处换行上测试过，**错误率 0.59%**。

## 功能

<table>
<tr>
<td width="50%"><img src="docs/images/popup-sentence.png" alt="翻译句子"></td>
<td width="50%"><img src="docs/images/popup-word.png" alt="查单词"></td>
</tr>
<tr>
<td><b>句子、段落</b>：清洗后交给 DeepSeek，边生成边显示；可以一键给出段落里的<b>术语解释</b>。</td>
<td><b>单词</b>：本地词典瞬间出结果，不花钱。显示音标、发音、词性、变形、考试标签和真实例句。</td>
</tr>
</table>

<img src="docs/images/click-word.png" width="520" alt="点原文里的单词查词典">

**点原文里的单词**：翻译句子时，原文里任何一个英文单词都可以点，旁边会弹出词典卡片。

- **全局快捷键**：默认 ⌘D，可以在主面板里改。在任何程序里都能用：Edge、Chrome、预览、Zotero、终端……
- **划词弹窗**：使用系统原生的液态玻璃（macOS 26 起；更早的系统显示为毛玻璃），不抢焦点，原来那个程序里的选中状态不受影响。按 Esc 或点别处关闭，📌 可以固定。
- **整篇 PDF 翻译**：拖入论文，公式、图表、表格保持原样，输出双语对照版和纯译文版。显示真实进度和预估费用，在后台运行。
- **提示词可自定义**：三个功能（翻译、术语解释、AI 例句）的系统提示词、温度、输出长度都能改。可以预览实际发出的请求，还能直接试运行。
- **花费透明**：按 DeepSeek 官方价格（区分高峰和低峰）统计今天和累计的花费。

<table>
<tr>
<td width="50%"><img src="docs/images/panel-general.png" alt="主面板：通用"></td>
<td width="50%"><img src="docs/images/panel-prompts.png" alt="主面板：提示词"></td>
</tr>
<tr>
<td width="50%"><img src="docs/images/panel-pdf.png" alt="主面板：PDF 翻译"></td>
<td width="50%"><img src="docs/images/panel-about.png" alt="主面板：关于"></td>
</tr>
</table>

## 安装

1. 从 [Releases](https://github.com/azuimi/Rem/releases/latest) 下载 `Rem-x.y.z.dmg`，打开后把 Rem 拖进「应用程序」文件夹。同时支持 Apple 芯片和 Intel 芯片。
2. **第一次打开**：Rem 是个人开源项目，没有经过苹果的付费公证，所以第一次打开时系统会拦一下。按下面做一次，之后就和普通 App 一样：
   - 双击 Rem，系统提示无法打开时，点「完成」；
   - 打开「系统设置 → 隐私与安全性」，在页面底部 Rem 那一行点「仍要打开」，然后输入开机密码确认；
   - 熟悉终端的话，也可以直接运行：`xattr -dr com.apple.quarantine /Applications/Rem.app`
3. **授予辅助功能权限**：系统会弹出提示，在「系统设置 → 隐私与安全性 → 辅助功能」里打开 Rem。读取选中的文字需要这个权限。
4. **填入 DeepSeek API Key**：在 [platform.deepseek.com](https://platform.deepseek.com/api_keys) 创建，粘贴到主面板的「通用」页。Key 只保存在本机钥匙串里。
5. （可选）**PDF 翻译引擎**：

   ```bash
   brew install uv               # 如果还没有 uv
   uv tool install pdf2zh-next
   ```

   第一次翻译 PDF 时，会自动下载约 340 MB 的版面识别模型和字体。

## 使用

| 你选中的是 | Rem 的处理 | 费用 |
|---|---|---|
| 1 个英文单词 | 本地词典 + 离线例句；需要时点「AI 翻译」「AI 例句」 | 免费 |
| 2–4 个词的短语 | 词典里有这个短语就显示词条，同时让大模型翻译 | 约 ¥0.0003 |
| 句子、段落 | 清洗后交给大模型翻译；可点「术语解释」 | 约 ¥0.0003–0.001 / 次 |
| 整篇 PDF | 主面板 → PDF 翻译 | 18 页论文约 ¥0.25（开术语表）/ ¥0.14 |

> 价格按 DeepSeek V4.1 Flash、关闭深度思考计算，是低峰价。工作日 9–12 点、14–18 点（北京时间）为高峰价，翻倍。

菜单栏的小猫图标 → 「打开主面板」，可以修改：

- **通用**：快捷键、模型（V4.1 Flash / V4 Pro）、深度思考、API Key、划词选项、开机启动
- **提示词**：编辑系统提示词和参数，预览请求，试运行
- **PDF 翻译**：拖入文件，选择页码和输出格式，查看进度和最近的翻译记录
- **关于**：识别规则、文字清洗规则、测试框、运行状态

## 隐私

- 选中的文字**只会发给 DeepSeek**（api.deepseek.com），用来翻译。Rem 没有服务器，不做任何统计上报。
- API Key 保存在 macOS 钥匙串里，只有 Rem 能读取。PDF 翻译时，Key 通过环境变量传给引擎，不出现在命令行参数里。
- 取词需要模拟一次 ⌘C，Rem 会先备份剪贴板（包括图片等所有格式），读完立刻原样还原。
- 调试日志默认关闭；打开后也只记录各步骤的耗时和 token 用量，不记录你选中的文字。

## 从源码构建

需要：macOS 13+、Xcode 16+（Swift 5.10+）、Python 3。

```bash
git clone https://github.com/azuimi/Rem.git
cd Rem
scripts/fetch-data.sh        # 下载 ECDICT 词典和 Tatoeba 例句（约 90 MB）
scripts/setup-signing.sh     # 只需一次：在单独的钥匙串里创建本地自签名证书
scripts/build-app.sh         # 构建并安装到 ~/Applications，然后启动
swift test                   # 17 个单元测试
```

用固定的自签名证书签名，是为了让重新编译后的版本还被系统认作同一个应用，辅助功能权限和钥匙串授权不会失效。`scripts/package-release.sh` 会打出同时支持 Apple 芯片和 Intel 的 DMG 安装包（需要 `uv` 来运行 dmgbuild）。

## 架构

```
                 ┌──────────────── Rem.app（Swift，常驻约 15 MB）────────────────┐
 选中文字按 ⌘D ─▶ │ 快捷键 → 取词 → 清洗 → 判断单词 / 短语 / 句子                      │
                 │              ├─ 单词 → 内存映射词典 + 离线例句 → 词典卡片        │
                 │              └─ 句子 → DeepSeek（流式）→ 液态玻璃弹窗            │
 菜单栏 / 主面板 ─▶ │ SwiftUI 主面板（打开才创建，关闭即释放）                          │
                 └──────────────────────────┬────────────────────────────────────┘
                                            │ 仅在翻译 PDF 时
                                            ▼
                         Python 子进程：pdf2zh_next / BabelDOC
                  （版面识别 + DeepSeek；进度以 JSON 行传回，翻完退出）
```

| 部分 | 技术 |
|---|---|
| 划词弹窗 | AppKit 不抢焦点的浮动面板；运行时调用系统的 `NSGlassEffectView`（液态玻璃） |
| 主面板 | SwiftUI |
| 全局快捷键 | Carbon `RegisterEventHotKey`：不需要额外权限，空闲时 CPU 为 0 |
| 取词 | 先用辅助功能接口（`AXSelectedText`）；不支持的程序（如 Edge 的 PDF 阅读器）改用模拟 ⌘C，并完整备份、还原剪贴板 |
| 文字清洗 | 合并断行、拼回断词（词典 + 词频 + 常见前缀判断）、统一特殊字符、去掉引用编号 |
| 词典 | ECDICT 77 万词条 → 自定义二进制格式，用内存映射读取，二分查找，查一次约 7 µs |
| 例句 | Tatoeba 7.3 万对中英句子，按词的原形建立索引（3.4 MB） |
| 网络 | 基于 Network.framework 自己实现 HTTPS 和流式解析：逐个尝试 DeepSeek 的服务器地址并完整校验证书；按下快捷键就开始建连接，和取词同时进行；连接会复用 |
| PDF | [pdf2zh_next](https://github.com/PDFMathTranslate/PDFMathTranslate-next)（BabelDOC）作为外部引擎，用一个小的 Python 驱动脚本把进度转成 JSON |

```
Sources/RemCore/   纯逻辑，有单元测试：TextCleaner、EcDict（词典 / 例句）、HTTP 与流式解析、计费、提示词与识别规则
Sources/Rem/       应用：AppDelegate、SelectionGrabber、DeepSeekClient、ResultPanel、WordTextView、MainPanel、PDFTranslator …
Resources/         图标、Info.plist、PDF 驱动脚本（pdfbridge/）、第三方声明
tools/             数据和图标的生成脚本、断词规则评测（eval_dehyphen.py）
scripts/           fetch-data / setup-signing / build-app / package-release
```

## 性能

在 M1 MacBook Air（8 GB 内存）上实测：

| 指标 | 结果 |
|---|---|
| 常驻内存 | 约 12–20 MB（预热前 / 后） |
| 按下快捷键 → 弹窗出现 | 0.05–0.15 秒 |
| 按下快捷键 → 译文首字 | 0.2–0.5 秒 |
| 查一次本地词典 | 约 7 µs |
| 程序本体 / 整个应用 | 880 KB / 66 MB（其中词典 62 MB） |

## 路线图

- [ ] Windows 版
- [ ] 扫描版 PDF 的文字识别
- [ ] 更多大模型服务
- [ ] 苹果公证（需要 Apple 开发者账号）

## 致谢与许可

- 词典：[ECDICT](https://github.com/skywind3000/ECDICT)（MIT）
- 例句：[Tatoeba](https://tatoeba.org)（CC BY 2.0 FR），中文已统一转为简体
- PDF 翻译引擎：[PDFMathTranslate-next](https://github.com/PDFMathTranslate/PDFMathTranslate-next) / [BabelDOC](https://github.com/funstory-ai/BabelDOC)（AGPL-3.0，需要单独安装，不随 Rem 分发）
- 翻译模型：[DeepSeek](https://www.deepseek.com)

Rem 以 [GNU AGPL-3.0](LICENSE) 开源。第三方数据的许可证见 [`Resources/THIRD_PARTY_NOTICES.txt`](Resources/THIRD_PARTY_NOTICES.txt)。

---

<details>
<summary><b>English summary</b></summary>

Rem is a native macOS menu-bar translator for reading English papers. Select text anywhere and press ⌘D:
single words are looked up in a bundled offline dictionary (ECDICT + Tatoeba example sentences, free and instant);
sentences are cleaned (PDF line breaks, words split at line ends, citation markers) and streamed from DeepSeek into a
Liquid Glass popup, where any word of the original can be clicked for its dictionary entry. A SwiftUI main panel
manages the hotkey, model, prompts and whole-PDF bilingual translation (via the external pdf2zh_next/BabelDOC engine).
About 15 MB resident memory; no web views; no telemetry. Requires macOS 13+ and a DeepSeek API key. Licensed under AGPL-3.0.

</details>

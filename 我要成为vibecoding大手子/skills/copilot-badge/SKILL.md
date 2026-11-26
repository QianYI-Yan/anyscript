---
name: copilot-badge
description: Add official-style AI attribution badges ("powered by <模型/客户端>") to documents, pull requests, merge requests, README files, and other AI-assisted content. Auto-detects the current AI client and model from the environment, then builds and uses the matching badge (model badge before client badge). Use whenever creating a pull request or merge request, or when the user asks for a DeepSeek / Copilot / AI badge, powered-by attribution, or a reusable badge snippet.
---

# AI Attribution Badges（自动检测 + DeepSeek / Copilot 预置）

给文档 / PR / MR 加官方风格的 AI 归因徽章。**两个核心能力**：
1. **自动检测**当前环境的 AI 客户端与模型，**主动生成并使用**对应 badge
2. 已预置 **DeepSeek** 与 **GitHub Copilot** 的现成资产（URL + 本地 PNG/SVG）

---

## 零、自动检测并生成（首要步骤）

**每次需要打 badge 时，先检测环境再决定用哪个，不要硬编码品牌名。**

### 0.1 检测模型（排在前面）
- 依据：系统提示 / 会话元信息中的模型名（如 `DeepSeek V4.1 Flash`、`Claude ...`、`Gemini ...`）
- 提取**品牌**（模型名去掉版本号）：`DeepSeek V4.1 Flash` → `DeepSeek`

### 0.2 检测客户端（排在后面）
| 环境线索 | 客户端判定 |
|---|---|
| `~/.copilot/`、VS Code 扩展 `GitHub.copilot*`、`chatSessions`/`workspaceStorage` | **GitHub Copilot** |
| `~/.agents/skills`、`dsh`（DeepSeek Harness）相关目录/命令 | DeepSeek Harness（历史 badge 见 `dsh-badge/`）|
| `.cursor/` 配置或 Cursor 进程 | Cursor |
| JetBrains IDE 目录/插件 | JetBrains |
| 无法判定 | 只出模型 badge，或询问用户 |

### 0.3 确认图标可用（关键，别跳过）
```powershell
# ① 探测 Simple Icons 是否有该品牌（200=有，404=无）
Invoke-WebRequest "https://cdn.simpleicons.org/<slug>" -UseBasicParsing

# ② 验证 shields.io 是否真的渲染了图标（对比 526 字节基准）
$b = Invoke-WebRequest "https://img.shields.io/badge/X-Y-4D6BFE?style=flat-square&logo=<slug>" -UseBasicParsing
$b.RawContentLength   # >526 才算真渲染
```
> ⚠️ shields.io 传入无效 slug **不报错**，会静默退化为纯文字 badge。

### 0.4 生成 badge（顺序：模型 → 客户端）
```markdown
[![](https://img.shields.io/badge/powered_by-<模型>-4D6BFE?style=flat-square&logo=<模型slug>&logoColor=white)](<模型主页>)
[![](https://img.shields.io/badge/powered_by-<客户端>-4D6BFE?style=flat-square&logo=<客户端slug>&logoColor=white)](<客户端主页>)
```

### 0.5 排序规则（硬性）
**模型 badge 永远排在客户端 badge 前面。**
例：`DeepSeek`（模型）→ `GitHub Copilot`（客户端）。

---

## 一、预置资产（DeepSeek + Copilot）

### 1.1 DeepSeek（模型，放前面）
| 项目 | 值 |
|---|---|
| Shields.io URL | `https://img.shields.io/badge/powered_by-DeepSeek-4D6BFE?style=flat-square&logo=deepseek&logoColor=white` |
| Simple Icons slug | `deepseek` ✅（实测可用） |
| 链接目标 | `https://www.deepseek.com/` |
| 本地 PNG | [`deepseek-badge.png`](deepseek-badge.png)（942×120 源图，渲染 157×20）|
| 本地 SVG | [`deepseek-badge.svg`](deepseek-badge.svg) |

### 1.2 GitHub Copilot（客户端，放后面）
| 项目 | 值 |
|---|---|
| Shields.io URL | `https://img.shields.io/badge/powered_by-Copilot-4D6BFE?style=flat-square&logo=githubcopilot&logoColor=white` |
| Simple Icons slug | `githubcopilot` ✅（实测可用） |
| 链接目标 | `https://github.com/features/copilot` |
| 本地 PNG | [`copilot-badge.png`](copilot-badge.png)（846×120 源图，渲染 141×20）|
| 本地 SVG | [`copilot-badge.svg`](copilot-badge.svg) |

> 两者外观一致：左灰底 `powered by` + 白色品牌图标，右 `#4D6BFE` 蓝底品牌名，高 20px。

### 1.3 默认 Markdown（两个都带，DeepSeek 在前）
```markdown
[![](https://img.shields.io/badge/powered_by-DeepSeek-4D6BFE?style=flat-square&logo=deepseek&logoColor=white)](https://www.deepseek.com/)
[![](https://img.shields.io/badge/powered_by-Copilot-4D6BFE?style=flat-square&logo=githubcopilot&logoColor=white)](https://github.com/features/copilot)
```

只要其中一个时，单独使用对应 URL。不要链接时去掉外层 `[...](...)`：

```markdown
![](https://img.shields.io/badge/powered_by-DeepSeek-4D6BFE?style=flat-square&logo=deepseek&logoColor=white)
```

## 二、Simple Icons 品牌映射（实测结论）

| 品牌 | slug | 类型 | 可用 |
|---|---|---|---|
| DeepSeek | `deepseek` | 模型 | ✅ |
| Claude | `claude` | 模型 | ✅ |
| Google Gemini | `googlegemini` | 模型 | ✅ |
| Mistral AI | `mistralai` | 模型 | ✅ |
| Anthropic | `anthropic` | 模型厂商 | ✅ |
| GitHub Copilot | `githubcopilot` | 客户端 | ✅ |
| Cursor | `cursor` | 客户端 | ✅ |
| Windsurf | `windsurf` | 客户端 | ✅ |
| JetBrains | `jetbrains` | 客户端 | ✅ |
| Ollama | `ollama` | 客户端/运行时 | ✅ |
| GitHub | `github` | 平台 | ✅ |
| **OpenAI / ChatGPT** | — | 模型 | ❌ `openai`、`chatgpt` 均 404 |
| **VS Code** | — | 客户端 | ❌ `vscode`/`visualstudiocode`/`visualstudio` 均 404 |
| **Zhipu / Moonshot** | — | 模型 | ❌ 均 404 |

> 表里没有的品牌：**先用 0.3 的探测法实测**，再决定方案。

### 无 Simple Icons 图标时的兜底
1. **换图标源 + base64 内嵌**（URL 会很长，约 3000+ 字符）
   - Iconify：`https://api.iconify.design/logos/<name>.svg`
   - Devicon：`https://raw.githubusercontent.com/devicons/devicon/master/icons/<name>/<name>-original.svg`
   - 转 base64 → `logo=data:image/svg+xml;base64,<URL-safe base64>`（`+`→`%2B`、`/`→`%2F`、`=`→`%3D`）
2. **纯文字 badge**（最稳）：`https://img.shields.io/badge/powered_by-<品牌>-4D6BFE?style=flat-square`
3. **本地图片**：生成 PNG/SVG 放入本 skill 目录，文档里用相对路径引用

---

## 三、用法规则

- GitHub / GitLab Markdown 用 Shields.io URL；多个 badge 并列放同一行（空格分隔，不要换行）。
- **顺序固定：模型在前，客户端在后**（如 DeepSeek → Copilot）。
- 保持 badge 原始尺寸（20px 高），不要缩放或变形。
- 放在被标注文档 / 章节的末尾，除非用户指定其他位置。
- **不要替换**颜色（`4D6BFE`）、logo slug、label（`powered_by`）。
- 飞书等对远程图片导入不可靠的系统：**上传本目录的本地 PNG**（`deepseek-badge.png` / `copilot-badge.png`），不要现场重新生成。

---

## 四、生成新品牌 PNG 的方法（需要备用位图时）

用 `sharp` 把 shields.io 的 SVG 栅格化为 6x 位图（与原 `dsh-badge.png` 同规格）：
```powershell
npm install sharp
# node: sharp('<name>.svg', { density: 432 }).png().toFile('<name>.png')   // 72*6=432 → 6x
```
> ⚠️ **不要用 `msedge --headless --screenshot`**：本机会卡死并残留大量 Edge 进程（实测 72 个），sharp 方案 1 秒完成。

---

## 五、历史归档

旧的 `dsh-badge` skill（`powered by dsh`，指向 deepseek-harness）已归档到本目录的 `dsh-badge/` 子目录，**不再作为独立 skill 加载**。
除非用户明确要求 `dsh` 版本，否则不要使用；需要时参考 `dsh-badge/SKILL.md` 与 `dsh-badge/dsh-badge.png`。

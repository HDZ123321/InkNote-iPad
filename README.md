# InkNote — iPad 原生手写 + 打字混合笔记应用

基于 **SwiftUI + Apple PencilKit** 打造的轻量级 iPad 原生笔记软件，支持纯本地离线存储、纸张模板、多格式导出，并通过 **GitHub Actions** 自动打包未签名 `.ipa`。

## 核心特性

- **原生 Apple PencilKit 手写**：支持压感、倾斜、套索、像素/对象橡皮擦、Apple Pencil 双击与捏合、系统级防误触。
- **手写 + 打字混合编辑**：同一页面内无缝切换「打字模式」与「手写模式」，支持开启「仅 Pencil 手写」实现单指滚动页面 + Apple Pencil 随时批注。
- **纸张背景模板**：内置空白、横线、方格、点阵 4 种高清矢量纸张。
- **纯本地离线存储**：笔记元数据与 `PKDrawing` 原生笔迹文件均保存在 iPad 本地 `Documents` 目录，零订阅、零联网依赖。
- **多格式导出与备份**：
  - 导出高清 **PDF**（文字 + 手写笔迹合成，自动适配白底黑字）
  - 导出 **Markdown (`.md`)**
  - 导出 / 导入 **JSON 全量备份**（含所有文件夹、文字和手写笔迹）

## 使用 GitHub Actions 打包 `.ipa`

1. 在 GitHub 上新建一个仓库（私有或公开均可）。
2. 将本项目推送到 `main` 分支：
   ```bash
   git init
   git add .
   git commit -m "Initial commit: InkNote iPad app"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```
3. 打开仓库的 **Actions** 页面，等待 **Build Unsigned iOS IPA** 工作流运行完成（约 2~3 分钟）。
4. 在工作流底部的 **Artifacts** 中下载 `InkNote-unsigned-ipa`，解压得到 `InkNote-unsigned.ipa`。
5. 使用你的 `.p12` 证书与描述文件，在签名工具（如全能签 / 轻松签 / Feather / Sideloadly 等）中签名并安装到 iPad 即可。

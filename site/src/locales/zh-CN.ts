import type { ProductCopy } from "../site-kit/types";

export const messages = {
  copy: {
    title: "Folio | 在 Mac 上分栏阅读 Markdown、PDF 和代码",
    description:
      "用 Folio 打开本地文件夹，分栏对照文档、代码和表格，原地编辑文本。在 Finder 快速查看 Markdown，也可用 folio 命令预览智能体生成的报告。",
    headline: ["打开文件，", "并排阅读。"],
    intro: ["用 Folio 对照阅读文档、代码和表格，", "也能随时预览智能体生成的文件。"],
    workspace: "工作区",
    split: "分栏对照",
    imageAlt:
      "Folio 工作区左侧是 Field Notes 文件夹，右侧两个分栏分别显示 Welcome.md 和 Reading List.md。",
    splitCaption: "左边查资料，右边改笔记。",
    reading: "单栏阅读",
    readingAlt: "单栏阅读 Welcome.md，左侧是文件夹，右侧是 Markdown 大纲。",
    readingCaption: "点击右侧大纲，跳到想读的段落。",
    preview: "快速预览",
    previewTitle: "不离开对话，也能看报告。",
    previewBody:
      "让智能体把报告保存为 Result.md，再用下面的命令打开。报告会浮在对话旁边，方便你边看边问。",
    previewAlt: "Folio 浮窗显示 Result.md 的标题、正文和待查看文件表格。",
    previewHint: "按 Esc 关闭预览，或选择「Open in Folio」进入工作区继续阅读。",
    formats: "文件格式",
    formatsTitle: "能打开哪些文件？",
    formatsNote: "Mac 预览版支持这些格式。图片、音频和视频的兼容性取决于 macOS 的解码支持。",
    formatsList: [
      { icon: "document", name: "文档", formats: "Markdown、PDF、静态 HTML、RTF" },
      { icon: "code", name: "代码与文本", formats: "UTF-8 文本与源码文件" },
      { icon: "table", name: "表格", formats: "CSV、TSV" },
      { icon: "diagram", name: "图表", formats: "Mermaid、Vega-Lite" },
      { icon: "media", name: "媒体", formats: "图片、音频、视频" },
    ],
    faqTitle: "常见问题",
    faq: [
      {
        question: "需要先导入文件吗？",
        answer:
          "不需要。按 ⌘O 直接打开文件或文件夹。Folio 会记住你添加到侧栏的文件夹，文件仍保存在原处。",
      },
      {
        question: "阅读布局可以调整吗？",
        answer:
          "可以。每栏都有独立的标签页。拖动分隔线就能改变两栏的宽度，也可以切回单栏阅读。在设置里还能调整字体、字号和正文宽度。",
      },
      {
        question: "哪些文件可以编辑？",
        answer:
          "切换到源码模式，就能编辑支持的 UTF-8 Markdown、纯文本和代码文件。按 ⌘S 保存。PDF、图片等只读格式可以预览。",
      },
      {
        question: "怎么在 Finder 里预览 Markdown？",
        answer:
          "先打开一次 Folio，注册快速查看扩展。在「系统设置 → 通用 → 登录项与扩展 → 快速查看」中启用扩展，然后在 Finder 选中 Markdown 文件，按空格键预览。",
      },
      {
        question: "能查看 Git 变更吗？",
        answer:
          "可以。Git 视图能查看变更、文件历史和差异。它是只读的，暂存、提交和推送仍需使用你常用的 Git 工具。",
      },
      {
        question: "iPhone 和 iPad 也能用吗？",
        answer: "可以从源码构建适用于 iPhone 和 iPad 的 iOS 应用。本页提供的安装包仅适用于 Mac。",
      },
    ],
    downloadTitle: "下载 Mac 版 Folio",
    downloadDescription: "打开磁盘映像，将 Folio 拖到「应用程序」文件夹。",
  } satisfies ProductCopy,
  actions: {
    get: "下载 Mac 版",
    source: "GitHub",
    releases: "所有版本",
    guide: "使用指南",
    command: "安装命令行工具",
    agent: "配置智能体技能",
    ios: "构建 iOS 版",
    requirements: "macOS 14 及以上 · Apple Silicon",
    image: "查看完整截图",
    unavailable: "当前提供源码，尚无公开安装包。",
    available: "当前提供预览版，由 GitHub 托管。",
    preview: "预览版",
    license: "MIT 许可证",
    back: "返回顶部",
  },
  accessibility: {
    home: "首页",
    mainNavigation: "主导航",
    footerLinks: "页脚链接",
    languageLabel: "Read this page in English",
    languageName: "English",
    skipToContent: "跳到正文",
  },
  notFound: {
    title: "未找到页面",
    description: "未找到页面，请返回首页。",
    home: "中文首页",
  },
};

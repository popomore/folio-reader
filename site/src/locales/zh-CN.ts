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
      {
        icon: "document",
        name: "Markdown",
        formats: ".md、.markdown、.mdown、.mkd",
        href: "/zh/markdown",
      },
      { icon: "document", name: "PDF", formats: ".pdf", href: "/zh/pdf" },
      { icon: "document", name: "其他文档", formats: "静态 HTML、RTF" },
      { icon: "code", name: "代码与文本", formats: "UTF-8 文本与源码文件" },
      { icon: "table", name: "表格", formats: "CSV、TSV", href: "/zh/csv" },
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
    report: "阅读 Markdown 报告",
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
  formatGuides: {
    markdown: {
      slug: "markdown",
      title: "Mac Markdown 阅读器｜Folio",
      description:
        "在 Mac 上阅读、编辑和对照本地 Markdown。Folio 支持大纲、分栏、Finder 快速查看，也能用命令打开智能体生成的报告。",
      eyebrow: "Mac Markdown 阅读器",
      headline: "把 Markdown 放回项目里读。",
      intro:
        "直接打开文件或项目文件夹，一边参考、一边修改；无需移动文件，即可在排版阅读与源码之间切换。",
      benefitsTitle: "实用的 Markdown 工作区",
      benefits: [
        {
          title: "排版阅读",
          body: "以安静的文档视图阅读标题、列表、表格、链接、代码块和本地图片。",
        },
        { title: "大纲与分栏", body: "按标题跳转长文，也能把两个项目文件并排打开。" },
        { title: "原地编辑", body: "切换到源码或源码与实时预览，做完小修改后直接保存回原文件。" },
        {
          title: "在 Mac 上按空格键预览 Markdown",
          body: "在 Finder 选中 .md 文件，按空格键就能快速查看标题、表格和代码。要看本地配图，用 Folio 打开文件。",
        },
      ],
      workflowTitle: "阅读智能体生成的报告",
      workflow: [
        {
          title: "把报告和配图放在一起",
          body: "让智能体把报告存为 reports/Result.md，图表存为 reports/chart.png。在报告中用 ![图表](chart.png) 插入图片。",
        },
        {
          title: "在对话旁预览报告",
          body: "安装随应用提供的 folio 命令。在包含 reports 的目录中运行 folio preview reports/Result.md，检查浮窗里能否看到图表。",
        },
        {
          title: "分栏对照两个版本",
          body: "在浮窗中选择「Open in Folio」。打开分栏，在另一侧选择上一版报告，再用大纲定位两份文件中的同一节。",
        },
      ],
      detailsTitle: "Markdown 支持范围",
      details: [
        { term: "文件扩展名", description: ".md、.markdown、.mdown、.mkd" },
        { term: "编辑", description: "Mac 版可以编辑并保存 UTF-8 Markdown。" },
        {
          term: "本地内容",
          description: "相对链接和图片路径都以 Markdown 文件所在的文件夹为起点。",
        },
        {
          term: "Finder 预览",
          description:
            "先打开一次 Folio，再到「系统设置 → 通用 → 登录项与扩展 → 快速查看」启用 Folio。请选择不超过 2 MiB 的 UTF-8 文件。",
        },
      ],
      faqTitle: "Markdown 常见问题",
      faq: [
        {
          question: "为什么按空格键预览 Markdown 时看不到图表？",
          answer:
            "Finder 的快速查看会跳过 Markdown 中的图片。把 chart.png 和报告放在同一文件夹，在报告中写入 ![图表](chart.png)，再用 Folio 打开报告。网页上的图片需要先保存到本地，再改成相对路径。",
        },
        {
          question: "Folio 能替代代码编辑器吗？",
          answer:
            "Folio 适合阅读和小幅修改。重构、自动格式化和跨项目代码修改仍建议使用代码编辑器。",
        },
        {
          question: "可以对照两个 Markdown 文件吗？",
          answer: "可以。打开分栏后，在两边分别选择文件；左右两侧的标签页彼此独立。",
        },
        {
          question: "不用命令行怎么打开报告？",
          answer:
            "在 Folio 中按 ⌘O，选择报告或它所在的文件夹。要检查图片路径，点击文件类型，切换到源码或源码与实时预览。",
        },
      ],
      relatedLabel: "也支持",
      relatedTitle: "用 Folio 打开 PDF",
    },
    pdf: {
      slug: "pdf",
      title: "支持分栏的 Mac PDF 阅读器｜Folio",
      description:
        "在 Mac 上把本地 PDF 与 Markdown、代码或笔记并排打开。Folio 用文件夹组织项目，支持分栏、标签页、命令预览和分享。",
      eyebrow: "Mac PDF 阅读器",
      headline: "让 PDF 留在工作现场。",
      intro:
        "从项目文件夹直接打开本地 PDF，把它放在笔记或代码旁边，在相关文件之间切换，无需复制导入。",
      benefitsTitle: "在项目中阅读 PDF",
      benefits: [
        {
          title: "原生 PDF 视图",
          body: "在 Folio 工作区或浮动预览中，用系统 PDF 渲染器阅读本地文档。",
        },
        { title: "分栏与标签页", body: "把 PDF 资料放在 Markdown、源码、表格或另一份文档旁边。" },
        {
          title: "保留文件夹上下文",
          body: "在同一工作区浏览附近的项目文件，不必把副本导入独立资料库。",
        },
        { title: "打开与分享", body: "从终端启动 PDF、复制文件路径，或使用 macOS 分享菜单。" },
      ],
      workflowTitle: "打开 PDF 文件",
      workflow: [
        {
          title: "打开文件或文件夹",
          body: "按 ⌘O 选择 PDF，或打开它所在的项目文件夹，继续浏览相关文件。",
        },
        { title: "安排工作区", body: "打开分栏，一边选择 PDF，另一边放笔记、代码或数据。" },
        {
          title: "使用浮动预览",
          body: "运行 folio preview Reference.pdf，把文档放在其他应用旁边，同时保留原工作区。",
        },
      ],
      detailsTitle: "PDF 支持范围",
      details: [
        { term: "文件扩展名", description: ".pdf" },
        { term: "渲染", description: "Mac 版使用系统原生 PDF 渲染器。" },
        { term: "编辑", description: "Folio 中的 PDF 为只读格式。" },
        { term: "存储", description: "文件保留在原本的本地文件夹中，无需导入。" },
      ],
      faqTitle: "PDF 常见问题",
      faq: [
        {
          question: "Folio 能编辑或批注 PDF 吗？",
          answer: "不能。Folio 中的 PDF 为只读。批注、填写表单或调整页面请使用专用 PDF 编辑器。",
        },
        {
          question: "可以一边看 PDF 一边写 Markdown 吗？",
          answer: "可以。PDF 放一栏，Markdown 放另一栏；两侧都能独立使用标签页。",
        },
        {
          question: "Folio 会上传 PDF 吗？",
          answer: "不会。Folio 原地打开本地文件，只有当你主动选择分享操作时才会发送文件。",
        },
        {
          question: "怎么发一个能在线阅读 PDF 的链接？",
          answer:
            "先在 Folio 里分栏对照两个版本。确认定稿可以在线分享后，再登录 CanvasMesh，上传定稿并设置链接有效期。未设密码的公开链接允许任何拿到链接的人阅读文件。",
          link: {
            href: "https://canvasmesh.app/docs/guides/sharing",
            label: "用 CanvasMesh 创建限时 PDF 分享链接（英文）",
          },
        },
      ],
      relatedLabel: "也支持",
      relatedTitle: "用 Folio 阅读和编辑 Markdown",
    },
    csv: {
      slug: "csv",
      title: "Mac 上的 CSV 和 TSV 查看器｜Folio",
      description:
        "在 Mac 上用 Folio 只读预览本地 CSV、TSV 文件，分栏对照两份导出结果。查看分隔符、表头和预览限制，排查数据挤在一列的原因。",
      eyebrow: "Mac CSV 和 TSV 查看器",
      headline: "并排核对两份表格",
      intro:
        "把昨天和今天导出的 CSV 放在左右两栏，按表头找到要核对的列。编号 0042 会保留开头的两个零，原文件也留在原处。",
      benefitsTitle: "从 CSV 到表格",
      tableExample: {
        caption: "这两行 CSV 在 Folio 中的预览",
        explanation:
          "第一行是表头。第二行里的 Portland, OR 用英文双引号括起来，地名中的逗号就不会把它拆成两列。核对另一份表格时，先找到编号 0042，再看数量是否仍为 18。",
      },
      workflowTitle: "在 Mac 上对照两个文件",
      workflow: [
        { title: "打开文件夹", body: "把存放导出文件的文件夹添加到 Folio 侧栏。" },
        { title: "选中第一份文件", body: "单击 .csv 或 .tsv 文件，确认表头和数据列是否对齐。" },
        {
          title: "在另一栏打开第二份",
          body: "按住 Option 键单击另一份文件。两栏独立显示，按同一编号查找对应记录。",
        },
      ],
      detailsTitle: "表格预览范围",
      details: [
        { term: "分隔符", description: ".csv 使用英文逗号，.tsv 使用制表符（Tab）。" },
        { term: "文件大小与编码", description: "Folio 工作区支持不超过 8 MiB 的 UTF-8 表格文件。" },
        {
          term: "行数与列数",
          description: "首条记录用作表头，另显示最多 500 行数据，最多显示 80 列。",
        },
        {
          term: "编辑",
          description: "表格为只读。要修改单元格，请在原来的表格工具中编辑并重新导出。",
        },
      ],
      faqTitle: "常见问题",
      faq: [
        {
          question: "为什么所有数据都挤在一列？",
          answer:
            "检查分隔符。若原文件用分号分列，请重新导出为逗号分隔的 CSV 或制表符分隔的 TSV。只改扩展名不会转换内容。",
        },
        {
          question: "为什么第一条数据成了表头？",
          answer: "Folio 把首条记录作为列名。若导出文件没有表头，请在导出时勾选包含列名。",
        },
        {
          question: "为什么看不到后面的行？",
          answer:
            "预览只显示前 500 行数据，后面的记录仍保存在原文件里。超过 8 MiB 的文件需要先拆分，再分别打开。",
        },
      ],
      relatedLabel: "也支持",
      relatedTitle: "用 Folio 阅读和编辑 Markdown",
    },
  },
};

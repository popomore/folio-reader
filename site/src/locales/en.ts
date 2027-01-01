import type { ProductCopy } from "../site-kit/types";

export const messages = {
  copy: {
    title: "Folio | Read Markdown, PDFs and code side by side on Mac",
    description:
      "Compare local files in split view, edit text and preview Markdown in Finder. Open reports from your terminal or AI agent with the folio command.",
    headline: ["Your files, ", "side by side."],
    intro: [
      "Folio opens Markdown, PDFs, code, and tables on your Mac. ",
      "Compare project files or preview your agent’s latest work.",
    ],
    workspace: "Workspace",
    split: "Split view",
    imageAlt:
      "Folio showing Welcome.md and Reading List.md in separate panes beside the Field Notes folder.",
    splitCaption: "Keep a reference open while you edit your notes in the other pane.",
    reading: "Reading view",
    readingAlt:
      "Welcome.md in a single reading pane with folders on the left and a Markdown outline on the right.",
    readingCaption: "Use the outline to jump between headings in a long document.",
    preview: "Quick preview",
    previewTitle: "Check a file without losing your place.",
    previewBody:
      "Ask your agent to save a report as Result.md, then run this command. The report opens in a floating window beside your conversation.",
    previewAlt:
      "Folio’s quick preview of Result.md, with formatted headings and a table of files to review.",
    previewHint:
      "Press Esc to close the preview, or choose “Open in Folio” to keep reading in the workspace.",
    formats: "Formats",
    formatsTitle: "What can I open?",
    formatsNote:
      "The Mac preview reads these formats. Image, audio, and video support depends on the decoders in macOS.",
    formatsList: [
      {
        icon: "document",
        name: "Markdown",
        formats: ".md, .markdown, .mdown, .mkd",
        href: "/markdown",
      },
      { icon: "document", name: "PDF", formats: ".pdf", href: "/pdf" },
      { icon: "document", name: "Static HTML", formats: ".html, .htm", href: "/html" },
      { icon: "document", name: "Rich text", formats: "RTF" },
      { icon: "code", name: "Code & text", formats: "UTF-8 text and source files" },
      { icon: "table", name: "Tables", formats: "CSV, TSV", href: "/csv" },
      { icon: "diagram", name: "Diagrams", formats: "Mermaid, Vega-Lite" },
      { icon: "media", name: "Media", formats: "Images, audio, video" },
    ],
    faqTitle: "FAQ",
    faq: [
      {
        question: "Do I need to import my files?",
        answer:
          "No. Press ⌘O to open a file or folder directly. Folio remembers folders you add to the sidebar, and the files stay in their original locations.",
      },
      {
        question: "Can I adjust the reading layout?",
        answer:
          "Yes. Each pane has its own tabs. Drag the divider to give one file more room, or switch to a single pane. You can also adjust the font, text size, and reading width in Settings.",
      },
      {
        question: "Which files can I edit?",
        answer:
          "Switch to source mode to edit supported UTF-8 Markdown, plain text, and code files. Press ⌘S to save. PDFs, images, and other read-only formats open for viewing.",
      },
      {
        question: "How do I preview Markdown in Finder?",
        answer:
          "Open Folio once to register the Quick Look extension. Enable it in System Settings under General → Login Items & Extensions → Quick Look. Select a Markdown file in Finder and press Space.",
      },
      {
        question: "Can I review Git changes?",
        answer:
          "Yes. The Git view shows changes, file history, and diffs. It’s read-only, so use your usual Git tools to stage, commit, or push.",
      },
      {
        question: "Is Folio available for iPhone and iPad?",
        answer:
          "You can build the iOS app from source for iPhone and iPad. The download on this page is for Mac.",
      },
    ],
    downloadTitle: "Get Folio for Mac",
    downloadDescription: "Open the disk image and drag Folio to Applications.",
  } satisfies ProductCopy,
  actions: {
    get: "Download for Mac",
    source: "GitHub",
    releases: "All releases",
    guide: "Setup guide",
    command: "Install the command",
    agent: "Set up the agent skill",
    ios: "Build for iOS",
    requirements: "macOS 14+ · Apple Silicon",
    image: "View full screenshot",
    unavailable: "Source is available. A public download is not available yet.",
    available: "This is a preview release from GitHub.",
    preview: "Preview build",
    license: "MIT license",
    back: "Back to top",
  },
  accessibility: {
    home: "home",
    mainNavigation: "Main navigation",
    footerLinks: "Footer links",
    languageLabel: "用中文阅读此页",
    languageName: "中文",
    skipToContent: "Skip to content",
  },
  notFound: {
    title: "Page not found",
    description: "Page not found. Please return to the homepage.",
    home: "English homepage",
  },
  formatGuides: {
    markdown: {
      slug: "markdown",
      title: "Markdown reader for Mac | Folio",
      description:
        "Read, edit and compare local Markdown files on Mac. Folio adds an outline, split panes, Finder Quick Look and a command for agent-generated reports.",
      eyebrow: "Markdown reader for Mac",
      headline: "Read Markdown in context.",
      intro:
        "Open a file or its project folder, keep a reference beside your draft, and switch between rendered Markdown and source without moving the file.",
      benefitsTitle: "A practical Markdown workspace",
      benefits: [
        {
          title: "Rendered reading",
          body: "Read headings, lists, tables, links, code blocks and local images in a quiet document view.",
        },
        {
          title: "Outline and split panes",
          body: "Jump through long documents by heading, or keep two project files open side by side.",
        },
        {
          title: "Edit the original",
          body: "Switch to source or source with live preview, make a small change, and save it back to the same local file.",
        },
        {
          title: "Quick Look and CLI",
          body: "Preview Markdown from Finder, the terminal, Raycast or an agent without opening a second editor workflow.",
        },
      ],
      workflowTitle: "Open a Markdown file",
      workflow: [
        {
          title: "Open the project",
          body: "Press ⌘O and choose a Markdown file or folder. Folio reads it in place; no import is required.",
        },
        {
          title: "Choose the view",
          body: "Use the file-type control to switch between reading, source, and source with live preview.",
        },
        {
          title: "Preview from anywhere",
          body: "Run folio preview Report.md for a floating window, or select the file in Finder and press Space.",
        },
      ],
      detailsTitle: "Markdown support",
      details: [
        { term: "File extensions", description: ".md, .markdown, .mdown and .mkd" },
        { term: "Editing", description: "UTF-8 Markdown can be edited and saved on Mac." },
        {
          term: "Local content",
          description: "Relative links and images resolve from the opened project folder.",
        },
        {
          term: "Finder preview",
          description:
            "Enable Folio under System Settings → General → Login Items & Extensions → Quick Look.",
        },
      ],
      faqTitle: "Markdown questions",
      faq: [
        {
          question: "Does Folio replace my code editor?",
          answer:
            "Folio is designed for reading and small edits. Keep your editor for refactors, formatting automation and project-wide code changes.",
        },
        {
          question: "Can I compare two Markdown files?",
          answer:
            "Yes. Open a split pane, then choose a file in each pane. Tabs remain independent on both sides.",
        },
        {
          question: "Can an AI agent open its report in Folio?",
          answer:
            "Yes. Install the bundled folio command or agent skill, then open a saved Markdown report in a floating preview or the workspace.",
        },
      ],
      relatedLabel: "Also supported",
      relatedTitle: "Open PDF files in Folio",
    },
    pdf: {
      slug: "pdf",
      title: "PDF reader for Mac with split view | Folio",
      description:
        "Open local PDFs beside Markdown, code or notes on Mac. Folio keeps project files together and supports split panes, tabs, CLI preview and sharing.",
      eyebrow: "PDF reader for Mac",
      headline: "Keep PDFs beside your work.",
      intro:
        "Open a local PDF from its project folder, place it next to your notes or code, and move between related files without duplicating them.",
      benefitsTitle: "PDF reading inside the project",
      benefits: [
        {
          title: "Native PDF view",
          body: "Read local PDF documents with the system PDF renderer inside Folio's workspace or floating preview.",
        },
        {
          title: "Split panes and tabs",
          body: "Keep a PDF reference open beside Markdown, source code, a table or another document.",
        },
        {
          title: "Folder context",
          body: "Browse nearby project files from the same workspace instead of importing copies into a separate library.",
        },
        {
          title: "Open and share",
          body: "Launch a PDF from the terminal, copy its path, or use the macOS share sheet from Folio.",
        },
      ],
      workflowTitle: "Open a PDF file",
      workflow: [
        {
          title: "Open the file or folder",
          body: "Press ⌘O and select a PDF, or open the containing project folder to browse related files.",
        },
        {
          title: "Arrange the workspace",
          body: "Open a split pane and choose the PDF on one side and your notes, code or data on the other.",
        },
        {
          title: "Use a floating preview",
          body: "Run folio preview Reference.pdf when you want the document beside another app without changing your workspace.",
        },
      ],
      detailsTitle: "PDF support",
      details: [
        { term: "File extension", description: ".pdf" },
        { term: "Rendering", description: "PDFs use the native PDF renderer on macOS." },
        { term: "Editing", description: "PDF is a read-only format in Folio." },
        {
          term: "Storage",
          description:
            "Files stay in their original local folders; Folio does not require an import.",
        },
      ],
      faqTitle: "PDF questions",
      faq: [
        {
          question: "Can Folio edit or annotate a PDF?",
          answer:
            "No. PDF files are read only in Folio. Use a dedicated PDF editor for annotations, forms or page changes.",
        },
        {
          question: "Can I read a PDF beside a Markdown note?",
          answer:
            "Yes. Put the PDF in one pane and the Markdown file in the other, with independent tabs on both sides.",
        },
        {
          question: "Does Folio upload my PDF?",
          answer:
            "No. Folio opens the local file in place. Sharing occurs only when you choose a share action.",
        },
      ],
      relatedLabel: "Also supported",
      relatedTitle: "Read and edit Markdown in Folio",
    },
    csv: {
      slug: "csv",
      title: "CSV and TSV viewer for Mac | Folio",
      description:
        "Open local CSV and TSV files side by side on Mac. Compare exports in a read-only table, check delimiters and headers, and see why a file opens in one column.",
      eyebrow: "CSV and TSV viewer for Mac",
      headline: "Compare two exports.",
      intro:
        "Open yesterday’s CSV beside today’s and check a column under the same heading. An ID like 0042 keeps both leading zeros. Both files stay in their original folders.",
      benefitsTitle: "From CSV to table",
      tableExample: {
        caption: "How Folio displays these two lines",
        explanation:
          "The first line supplies the headings. Quotes around Portland, OR keep the comma inside the City cell. Find ID 0042 in the other export and check whether the count is still 18.",
      },
      workflowTitle: "Open two files side by side",
      workflow: [
        {
          title: "Open the folder",
          body: "Add the folder containing your exports to the Folio sidebar.",
        },
        {
          title: "Choose the first export",
          body: "Click a .csv or .tsv file and check that the values line up under the expected headings.",
        },
        {
          title: "Open the other pane",
          body: "Option-click the second file in the sidebar. Find the matching ID in each pane and compare the two rows.",
        },
      ],
      detailsTitle: "Table preview limits",
      details: [
        {
          term: "Delimiter",
          description: "Folio uses commas for .csv and tab characters for .tsv.",
        },
        {
          term: "Size and encoding",
          description: "The Folio workspace opens UTF-8 table files up to 8 MiB.",
        },
        {
          term: "Rows and columns",
          description:
            "The first record supplies the headings. The preview shows up to 500 data rows and 80 columns.",
        },
        {
          term: "Editing",
          description:
            "Table previews are read-only. To change a cell, edit the original spreadsheet and export it again.",
        },
      ],
      faqTitle: "CSV and TSV questions",
      faq: [
        {
          question: "Why does everything appear in one column?",
          answer:
            "Check the separator. If your spreadsheet uses semicolons, export it again as comma-separated CSV or tab-separated TSV. Renaming the file leaves its contents unchanged.",
        },
        {
          question: "Why is my first row a heading?",
          answer:
            "Folio treats the first record as column names. If the file has no header, include column names when you export it.",
        },
        {
          question: "Where are the remaining rows?",
          answer:
            "The preview stops after 500 data rows. The rest stay in the original file. If the file exceeds 8 MiB, split the export into smaller files before opening them.",
        },
      ],
      relatedLabel: "Also supported",
      relatedTitle: "Read and edit Markdown in Folio",
    },
    html: {
      slug: "html",
      title: "Local HTML viewer for Mac | Folio",
      description:
        "Open a local HTML report on Mac and read it beside your notes. Learn which parts of a page Folio displays and how to export a chart for offline reading.",
      eyebrow: "Local HTML viewer for Mac",
      headline: "Read a saved report.",
      intro:
        "Open report.html in Folio and put your notes beside it. The Mac preview shows the report’s headings, text and tables, so you can check the figures as you write.",
      benefitsTitle: "What will I see?",
      benefits: [
        {
          title: "A saved table",
          body: "If the export includes a table of weekly totals in the HTML, you can read those rows directly in Folio.",
        },
        {
          title: "An empty chart",
          body: "Some reports draw their charts with JavaScript when the page opens. Folio removes scripts from the preview, so the chart area may be blank.",
        },
        {
          title: "A static export",
          body: "Choose an export that includes the figures as text or a table. For a fixed copy of the chart, save the rendered page as a PDF.",
        },
        {
          title: "Notes beside the report",
          body: "Open a Markdown file in the other pane. Record the numbers and your comments there while keeping the original report intact.",
        },
      ],
      workflowTitle: "Open a local HTML file",
      workflow: [
        {
          title: "Choose the file",
          body: "Press ⌘O and select report.html, or add its folder to the sidebar and click the file.",
        },
        {
          title: "Check the export",
          body: "Look for the heading and the rows you need. If the page is nearly empty, open it in your browser to check whether it relies on scripts.",
        },
        {
          title: "Compare with your notes",
          body: "Option-click your notes in the sidebar to open them in the other pane. Use ⌘S to save changes to your Markdown file.",
        },
      ],
      detailsTitle: "Mac preview support",
      details: [
        { term: "Extensions", description: ".html and .htm" },
        { term: "Encoding", description: "Save the HTML as UTF-8." },
        { term: "File size", description: "The workspace opens files up to 8 MiB." },
        { term: "Editing", description: "HTML is read-only in the Mac preview linked here." },
      ],
      faqTitle: "HTML questions",
      faq: [
        {
          question: "Can I open the report from Terminal?",
          answer:
            "After installing the bundled command, run folio preview report.html in the report folder to open a floating preview.",
        },
        {
          question: "Why does the page look different from my browser?",
          answer:
            "Folio displays a simplified copy of the page. Layouts that depend on scripts or remote resources may change. Use a browser to check the original layout.",
        },
        {
          question: "How do I edit the HTML?",
          answer:
            "Use a text editor for the source file. Save it as UTF-8, then reopen it in this preview build to check the result.",
        },
      ],
      relatedLabel: "Keep the layout",
      relatedTitle: "Read the PDF export in Folio",
    },
  },
};

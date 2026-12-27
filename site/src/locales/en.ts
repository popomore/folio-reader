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
      { icon: "document", name: "Documents", formats: "Markdown, PDF, static HTML, RTF" },
      { icon: "code", name: "Code & text", formats: "UTF-8 text and source files" },
      { icon: "table", name: "Tables", formats: "CSV, TSV" },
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
};

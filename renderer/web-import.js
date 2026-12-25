import { importWebArticle } from "./web-import-core.js";

// Executed inside WKWebView.callAsyncJavaScript's async function body.
globalThis.FolioWebImport = importWebArticle;

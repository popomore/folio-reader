export type Locale = "en" | "zh";

export type FormatGuideCopy = (
  | { slug: "markdown" | "pdf"; benefits: { title: string; body: string }[] }
  | { slug: "csv"; tableExample: { caption: string; explanation: string } }
) & {
  title: string;
  description: string;
  eyebrow: string;
  headline: string;
  intro: string;
  benefitsTitle: string;
  workflowTitle: string;
  workflow: { title: string; body: string }[];
  detailsTitle: string;
  details: { term: string; description: string }[];
  faqTitle: string;
  faq: { question: string; answer: string; link?: { href: string; label: string } }[];
  relatedLabel: string;
  relatedTitle: string;
};

interface Screenshot {
  src: string;
  width: number;
  height: number;
}

export interface ProductCopy {
  title: string;
  description: string;
  headline: [string, string];
  intro: [string, string];
  workspace: string;
  split: string;
  imageAlt: string;
  splitCaption: string;
  reading: string;
  readingAlt: string;
  readingCaption: string;
  preview: string;
  previewTitle: string;
  previewBody: string;
  previewAlt: string;
  previewHint: string;
  formats: string;
  formatsTitle: string;
  formatsNote: string;
  formatsList: {
    icon: "document" | "code" | "table" | "diagram" | "media";
    name: string;
    formats: string;
    href?: string;
  }[];
  faqTitle: string;
  faq: { question: string; answer: string }[];
  downloadTitle: string;
  downloadDescription: string;
}

export interface Product {
  id: "folio";
  name: string;
  repository: string;
  guide: string;
  release?: {
    tag: string;
    url: string;
    download: string;
  };
  hero: Screenshot;
  reading: Screenshot;
  preview: Screenshot;
  copy: Record<Locale, ProductCopy>;
}

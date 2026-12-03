#[cfg(target_os = "ios")]
use nsh_core::prelude::*;
#[cfg(target_os = "ios")]
use nsh_platform_ios::{AppOptions, AppSource, Root, run_app};

#[cfg(target_os = "ios")]
#[component]
fn FolioHost() -> impl IntoElement {
    text("Folio")
}

#[cfg(target_os = "ios")]
fn main() {
    run_app(
        AppSource::Rust(Root::of::<FolioHost>()),
        AppOptions::default(),
    );
}

#[cfg(not(target_os = "ios"))]
fn main() {}

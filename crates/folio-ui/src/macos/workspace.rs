use super::{Action, Channel, Snapshot, symbol};
use nsh_core::{AccessibilityRole, prelude::*};
use serde_json::json;
use std::sync::Arc;

mod git;
pub(super) use git::{git_changes, git_header, git_history};

pub(super) fn status_bar(state: Signal<Snapshot>, channel: Arc<Channel>) -> impl IntoElement {
    let sidebar = channel.clone();
    view()
        .w_full()
        .h_full()
        .flex_row()
        .items_center()
        .px(px(7.0))
        .gap(px(9.0))
        .bg(move || surface(state.with(|state| state.dark)))
        .child(action_button(
            move || {
                if state.get().sidebar {
                    "Hide Folder Tree"
                } else {
                    "Show Folder Tree"
                }
            },
            "sidebar.left",
            move || sidebar.action("toggle_sidebar"),
        ))
        .child(
            view()
                .flex_row()
                .items_center()
                .gap(px(5.0))
                .h(px(23.0))
                .px(px(6.0))
                .rounded(px(4.0))
                .justify_center()
                .hover(|style| style.bg(rgb(0x8392a8).opacity(0.18)))
                .label(move || {
                    if state.get().showing_git {
                        "Back to Reading"
                    } else {
                        "Git"
                    }
                })
                .role(AccessibilityRole::Button)
                .on_press(move || channel.action("toggle_git"))
                .disabled(move || !state.get().git_available)
                .child(symbol(json!("arrow.triangle.branch"), 13.0))
                .child(
                    text(move || {
                        if state.get().showing_git {
                            "Back to Reading"
                        } else {
                            "Git"
                        }
                    })
                    .text_size(px(11.0))
                    .text_color(move || secondary(state.with(|state| state.dark))),
                ),
        )
}

fn header(state: Signal<Snapshot>) -> View {
    view()
        .w_full()
        .h(px(30.0))
        .flex_none()
        .flex_row()
        .items_center()
        .bg(move || surface(state.with(|state| state.dark)))
}

fn rule(state: Signal<Snapshot>) -> View {
    view()
        .w_full()
        .h(px(1.0))
        .flex_none()
        .bg(move || divider(state.with(|state| state.dark)))
}

fn heading(state: Signal<Snapshot>) -> Text {
    text(move || state.get().title)
        .text_size(px(12.0))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(move || foreground(state.with(|state| state.dark)))
}

pub(super) fn outline(state: Signal<Snapshot>, channel: Arc<Channel>) -> impl IntoElement {
    view()
        .w_full()
        .h_full()
        .bg(move || surface(state.with(|state| state.dark)))
        .child(header(state).px(px(12.0)).child(heading(state)))
        .child(rule(state))
        .child(when(
            move || state.with(|state| state.rows.is_empty()),
            move || {
                text(move || state.get().details)
                    .p(px(12.0))
                    .text_size(px(12.0))
                    .text_color(move || secondary(state.with(|state| state.dark)))
            },
        ))
        .child(
            scroll()
                .flex_1()
                .min_h(px(0.0))
                .child(view().p(px(10.0)).gap(px(2.0)).child(each(
                    move || state.with(|state| state.rows.clone()),
                    |row| row.id.clone(),
                    move |row, _| {
                        let channel = channel.clone();
                        hit_area()
                            .w_full()
                            .items_start()
                            .min_h(px(22.0))
                            .py(px(4.0))
                            .pl(move || px(row.get().depth as f32 * 9.0))
                            .label(move || row.get().title)
                            .tooltip(hint(state, move || row.get().title))
                            .disabled(move || state.get().disabled)
                            .on_press(move || {
                                channel.send(Action {
                                    name: "heading",
                                    id: Some(row.get().id),
                                })
                            })
                            .child(
                                text(move || row.get().title)
                                    .text_size(px(12.0))
                                    .text_color(move || foreground(state.with(|state| state.dark))),
                            )
                    },
                ))),
        )
}

fn hint(state: Signal<Snapshot>, value: impl Fn() -> String + 'static) -> impl IntoTooltip {
    view()
        .px(px(7.0))
        .py(px(4.0))
        .rounded(px(4.0))
        .border(px(1.0))
        .border_color(move || divider(state.with(|state| state.dark)))
        .bg(move || selection(state.with(|state| state.dark)))
        .child(
            text(value)
                .text_size(px(11.0))
                .text_color(move || foreground(state.with(|state| state.dark))),
        )
}

fn hit_area() -> View {
    view()
        .items_center()
        .justify_center()
        .rounded(px(4.0))
        .hover(|style| style.bg(rgb(0x8392a8).opacity(0.18)))
        .role(AccessibilityRole::Button)
}

fn action_button(
    label: impl Fn() -> &'static str + 'static,
    icon: &'static str,
    press: impl Fn() + 'static,
) -> impl IntoElement {
    view()
        .w(px(25.0))
        .h(px(23.0))
        .items_center()
        .justify_center()
        .rounded(px(4.0))
        .hover(|style| style.bg(rgb(0x8392a8).opacity(0.18)))
        .label(label)
        .role(AccessibilityRole::Button)
        .on_press(press)
        .child(symbol(json!(icon), 14.0))
}

fn surface(dark: bool) -> nsh_core::Color {
    rgb(if dark { 0x1d2129 } else { 0xf3f5f8 }).into()
}

fn secondary(dark: bool) -> nsh_core::Color {
    rgb(if dark { 0xb2b9c5 } else { 0x59616c }).into()
}

fn foreground(dark: bool) -> nsh_core::Color {
    rgb(if dark { 0xe4e7ed } else { 0x20242a }).into()
}

fn divider(dark: bool) -> nsh_core::Color {
    rgb(if dark { 0x353d4b } else { 0xd9dee6 }).into()
}

fn selection(dark: bool) -> nsh_core::Color {
    rgb(if dark { 0x303b4c } else { 0xdfe6f0 }).into()
}

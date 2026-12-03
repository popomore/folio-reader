use super::{Channel, Snapshot};
use nsh_base::{
    DataTable, DataTableApi, DataTableColumn, DataTableRange, DataTableRows, data_table,
};
use nsh_core::prelude::*;
use serde::Serialize;
use std::sync::Arc;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct TablePosition {
    name: &'static str,
    table_row: u32,
    progress: f64,
}

pub(super) fn preview(state: Signal<Snapshot>, channel: Arc<Channel>) -> impl IntoElement {
    let table = component_ref::<DataTable>();
    let restored = signal(false);
    let columns = move || {
        state.with(|state| {
            state
                .columns
                .iter()
                .enumerate()
                .map(|(index, title)| {
                    let mut column = DataTableColumn::default();
                    column.key = index.to_string().into();
                    column.title = Some(title.clone().into());
                    column
                })
                .collect::<Vec<_>>()
        })
    };
    let rows = move || {
        state.with(|state| {
            (0..state.columns.len()).fold(
                DataTableRows::new(state.table_rows.len()),
                |rows, index| {
                    rows.texts(
                        &index.to_string(),
                        state
                            .table_rows
                            .iter()
                            .map(|row| row.get(index).map(String::as_str).unwrap_or("")),
                    )
                },
            )
        })
    };
    view()
        .w_full()
        .h_full()
        .child(
            data_table()
                .component_ref(&table)
                .w_full()
                .flex_1()
                .columns(columns)
                .data(rows)
                .on_visible_rows_change(move |range: &DataTableRange| {
                    let visible = range.end.saturating_sub(range.start);
                    if visible == 0 {
                        return;
                    }
                    let (count, row, progress) = state.with(|state| {
                        (
                            state.table_rows.len() as u32,
                            state.table_scroll_row,
                            state.table_scroll_progress,
                        )
                    });
                    let last_start = count.saturating_sub(visible);
                    if !restored.get() {
                        let Some(api) = table.api::<DataTableApi>() else {
                            return;
                        };
                        restored.set(true);
                        let target = row
                            .filter(|row| *row < count)
                            .unwrap_or_else(|| {
                                (progress.clamp(0.0, 1.0) * f64::from(last_start)).round() as u32
                            })
                            .min(last_start);
                        if target != range.start {
                            api.scroll_to_row(target, Some(false));
                            return;
                        }
                    }
                    let progress = (f64::from(range.start.min(last_start))
                        / f64::from(last_start.max(1)))
                    .clamp(0.0, 1.0);
                    channel.send(TablePosition {
                        name: "table_position",
                        table_row: range.start,
                        progress,
                    });
                }),
        )
        .child(when(
            move || state.with(|state| state.truncated),
            || {
                text("Showing up to 500 rows and 80 columns.")
                    .text_size(px(12.0))
                    .p(px(8.0))
            },
        ))
}

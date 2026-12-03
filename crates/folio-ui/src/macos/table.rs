use super::Snapshot;
use nsh_base::{DataTableColumn, DataTableRows, data_table};
use nsh_core::prelude::*;

pub(super) fn preview(state: Signal<Snapshot>) -> impl IntoElement {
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
        .child(data_table().w_full().flex_1().columns(columns).data(rows))
        .child(when(
            move || state.with(|state| state.truncated),
            || {
                text("Showing up to 500 rows and 80 columns.")
                    .text_size(px(12.0))
                    .p(px(8.0))
            },
        ))
}

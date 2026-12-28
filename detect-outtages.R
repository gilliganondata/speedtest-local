# Find outtages in the speed test results: one or more failed tests in a row.
# Used by both of the results .qmd files.
#
# Only rows with a status of "error" count as failures. "rate_limited" rows are
# ignored, as those are Ookla declining to run a test, which says nothing about
# whether the internet connection was working.
#
# This looks at the order of the tests rather than assuming how often they run, so 
# it works regardless of the cron schedule. The exception is max_gap_mins: failures
# further apart than that (e.g., the computer was asleep) are separate outtages.
detect_outtages <- function(df_results, max_gap_mins = 90) {
  df_results |>
    filter(status != "rate_limited") |>
    arrange(start_time) |>
    mutate(is_error = status == "error",
           gap_mins = as.numeric(difftime(start_time, lag(start_time), units = "mins")),
           new_group = is_error != lag(is_error, default = FALSE) |
             coalesce(gap_mins > max_gap_mins, FALSE),
           group = cumsum(new_group)) |>
    filter(is_error) |>
    group_by(group) |>
    summarise(first_detected = min(start_time),
              last_detected = max(start_time),
              failed_tests = n()) |>
    # How long the failures spanned. The actual outtage could have started up to
    # one test earlier and ended up to one test later.
    mutate(span_mins = as.numeric(difftime(last_detected, first_detected, units = "mins")),
           outtage_duration = case_when(
             failed_tests == 1 ~ "Single failed test",
             span_mins < 60 ~ paste("At least", round(span_mins), "minutes"),
             TRUE ~ paste("At least", format(round(span_mins / 60, 1), nsmall = 1), "hours"))) |>
    select(first_detected, last_detected, failed_tests, outtage_duration)
}

# Format the outtages as a table
outtages_table <- function(df_outtages) {
  if (nrow(df_outtages) == 0) {
    return(tibble(Outtage = "None Detected") |>
             gt() |>
             tab_options(table.align = "left"))
  }
  
  df_outtages |>
    mutate(across(c(first_detected, last_detected),
                  ~ format(.x, "%d-%b-%Y %I:%M %p"))) |>
    gt() |>
    cols_label(first_detected = "First Detected",
               last_detected = "Last Detected",
               failed_tests = "Failed Tests",
               outtage_duration = "Outtage Duration") |>
    tab_options(table.align = "left") |>   # Left-justify entire table
    tab_style(style = cell_text(align = "center"),
              locations = cells_column_labels())
}

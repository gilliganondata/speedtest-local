# Simplified speedtest runner that just calls Ookla's Speed Test from the command
# line. It requires that the command line interface be installed first.
# See: https://www.speedtest.net/apps/cli

# Capture when the script started running. This is useful both to ensure that
# "internet down" results are recorded AND to help with reading the log files.
start_time <- format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")
# Output start time to console (and log it if running through cron)
cat("Speed test started at", start_time,"\n")

# Load required libraries
if (!require("pacman")) install.packages("pacman")
pacman::p_load(tidyverse,
               lubridate,
               jsonlite)      

# Set the file path for the logged results. Hard coding this so that, when
# running as a cron job, it still puts the results in the same location
# as the script.
results_loc <- "/Users/timwilson/R Projects/_personal_projects/speedtest-local/speedtest_log.csv"

# Run Speedtest CLI and capture everything it outputs. The results are JSON, but errors
# can be plain text, so those are captured, too (and copied to the log).
speedtest_output <- suppressWarnings(
  system("/opt/homebrew/bin/speedtest -f json --accept-license 2>&1", intern = TRUE)
)

# Pull out the actual test result, if there is one. Error messages can also be JSON,
# so only use a line that is a complete "result."
parse_result <- function(line) {
  parsed <- tryCatch(fromJSON(line), error = function(e) NULL)
  is_result <- is.list(parsed) && identical(parsed$type, "result") &&
    !is.null(parsed$timestamp) &&
    !is.null(parsed$download$bandwidth) && !is.null(parsed$upload$bandwidth) &&
    !is.null(parsed$download$latency$jitter) && !is.null(parsed$upload$latency$jitter)
  if (is_result) parsed else NULL
}
speedtest_result <- speedtest_output |> map(parse_result) |> compact()

# Record how the test went:
# - ok: the test ran
# - rate_limited: Ookla declined to run the test because of too many requests. This
#   says nothing about whether the internet connection is working.
# - error: anything else, including the internet being down
status <- case_when(length(speedtest_result) > 0 ~ "ok",
                    any(grepl("Limit reached|Too many requests", speedtest_output)) ~ "rate_limited",
                    TRUE ~ "error")

# If there is no result, make a row that is NAs for all values except the start time and
# the status. Otherwise, clean up the results so those can be logged
if(status != "ok"){
  
  cat(speedtest_output, sep = "\n")
  cat("Speed test started at", start_time, "failed to run. Status:", status, "\n")
  
  output_log_entry <- data.frame(start_time = start_time,
                                 timestamp_utc = NA,
                                 timestamp_local_tz = NA,
                                 local_tz = NA,
                                 download_mbps = NA,
                                 download_latency_iqm_ms = NA, 
                                 download_latency_jitter_ms = NA,
                                 upload_mbps = NA,
                                 upload_latency_iqm_ms = NA, 
                                 upload_latency_jitter_ms = NA,
                                 result.url = NA,
                                 status = status)
} else {
  
  # Make a simplified data frame. "bandwidth" is provided in "bytes/sec",
  # so divide by 125,000 to get Mbps: 1 byte = 8 bits; 1 Mb = 1,000,000 bits
  output_log_entry <- speedtest_result[[1]] |> 
    as.data.frame() |> 
    mutate(start_time = start_time,
           status = status,
           timestamp_utc = ymd_hms(timestamp),    # Date/time in UTC
           timestamp_local_tz = ymd_hms(as.character(ymd_hms(timestamp, tz = ""))), # Date/time in local timezone
           local_tz = Sys.timezone(), # The local timezone
           download_mbps = download.bandwidth/125000,  # Download bandwidth in Mbps
           upload_mbps = upload.bandwidth/125000       # Upload bandwidth in Mbps
    ) |> 
    select(start_time,
           timestamp_utc,
           timestamp_local_tz,
           local_tz,
           download_mbps,
           # Interquartile mean of download of packets in milliseconds
           download_latency_iqm_ms = download.latency.iqm, 
           # Variation in the latency of the download (higher # is worse) in milliseconds
           download_latency_jitter_ms = download.latency.jitter,
           upload_mbps,
           # Interquartile mean of upload of packets in milliseconds
           upload_latency_iqm_ms = upload.latency.iqm, 
           # Variation in the latency of the upload (higher # is worse) in milliseconds
           upload_latency_jitter_ms = upload.latency.jitter,
           # URL to view the results of the test in a browser
           result.url,
           # How the test went
           status)
  
  cat("Speed test started at", start_time, "ran successfully. Output log entry created.\n")
  
}

# Append to the log of results (or create the file if it doesn't)
if(file.exists(results_loc)){
  current_log <- read_csv(results_loc, show_col_types = FALSE)
  # Logs created before the status column was added won't have it
  if(!"status" %in% names(current_log)){
    current_log <- current_log |> 
      mutate(status = if_else(is.na(download_mbps), "error", "ok"))
  }
  # Append the latest results
  update_log <- current_log |> 
    bind_rows(output_log_entry)
} else {
  update_log <- output_log_entry
}

# Write out the updated results
write_csv(update_log, results_loc)

cat("Speed test started at", start_time, "completed. Status:", status, "- Results log updated.",
    "Script completed at",format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z"), "\n")

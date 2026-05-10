# Broadcast Scraper Usage Guide

This document provides an overview of the optimized broadcast scraping system and how to use it effectively.

## Features

- **Parallel Processing**: Process multiple broadcasts simultaneously to improve performance
- **Rate Limiting**: Control request frequency to avoid overloading servers
- **Content Caching**: Reduce duplicate requests for the same content
- **Error Monitoring**: Track and report scraping errors
- **Performance Statistics**: Collect metrics on scraping performance

## Available Rake Tasks

### 1. Scrape a Specific Broadcast

```bash
rake scrape:broadcasts BROADCAST_ID=1 [START_DATE=YYYY-MM-DD] [END_DATE=YYYY-MM-DD] [THROTTLE_SECS=1] [PARALLEL_WORKERS=4]
```

**Parameters:**
- `BROADCAST_ID`: (Required) The ID of the broadcast to scrape
- `START_DATE`: (Optional) The date to start scraping from (YYYY-MM-DD format)
- `END_DATE`: (Optional) The date to end scraping at (YYYY-MM-DD format)
- `THROTTLE_SECS`: (Optional) Number of seconds to wait between requests (default: 0)
- `PARALLEL_WORKERS`: (Optional) Number of parallel workers for processing broadcast pages (default: 0, which means sequential processing)

### 2. Scrape Unscraped Broadcasts

```bash
rake scrape:unscraped_broadcasts [BROADCAST_COUNT=5] [THROTTLE_SECS=1] [PARALLEL_WORKERS=4] [SEQUENTIAL=true|false]
```

**Parameters:**
- `BROADCAST_COUNT`: (Optional) Number of unscraped broadcasts to process (default: 1, use 'all' for all broadcasts)
- `THROTTLE_SECS`: (Optional) Number of seconds to wait between requests (default: 0)
- `PARALLEL_WORKERS`: (Optional) Number of parallel workers for processing broadcast pages (default: 4)
- `SEQUENTIAL`: (Optional) If 'true', processes broadcasts one by one; if 'false', processes them in parallel (default: 'false')

### 3. Scrape All Active Broadcasts

```bash
rake scrape:all_active_broadcasts [THROTTLE_SECS=1] [PARALLEL_WORKERS=4] [HOURLY_BY_AIR_DAY=true|false] [SCRAPE_INACTIVE=true|false]
```

**Parameters:**
- `THROTTLE_SECS`: (Optional) Number of seconds to wait between requests (default: 0)
- `PARALLEL_WORKERS`: (Optional) Number of parallel workers for processing broadcast pages (default: 4)
- `HOURLY_BY_AIR_DAY`: (Optional) If 'true', scrapes broadcasts that aired today and ended within the last 90 minutes (default: 'false')
- `SCRAPE_INACTIVE`: (Optional) If 'true', also scrapes inactive broadcasts (default: 'false')

## Configuration Recommendations

### For Development/Testing

```bash
rake scrape:broadcasts BROADCAST_ID=1 THROTTLE_SECS=0 PARALLEL_WORKERS=2
```

### For Production (Low Server Load)

```bash
rake scrape:broadcasts BROADCAST_ID=1 THROTTLE_SECS=1 PARALLEL_WORKERS=4
```

### For Production (Heavy Server Load Protection)

```bash
rake scrape:broadcasts BROADCAST_ID=1 THROTTLE_SECS=3 PARALLEL_WORKERS=2
```

## Parallelization Notes

- **Inside each broadcast**: The `PARALLEL_WORKERS` parameter controls how many broadcast pages are processed simultaneously within a single broadcast. This is useful for speeding up the scraping of individual broadcasts with many pages.
- **Across broadcasts**: When using `scrape:unscraped_broadcasts`, the `SEQUENTIAL` parameter determines whether broadcasts are processed one-by-one (sequentially) or with parallelism within each broadcast.

## Error Handling

The system automatically retries failed requests and logs errors. If a broadcast encounters too many errors, it will be skipped. For debugging purposes, detailed logs are available in the application logs.

# Quick Reference: Scraper Rake Tasks

## 1. Scrape a Specific Broadcast

```bash
rake scrape:broadcasts BROADCAST_ID=1 [START_DATE=YYYY-MM-DD] [END_DATE=YYYY-MM-DD] [THROTTLE_SECS=1] [PARALLEL_WORKERS=4]
```

## 2. Scrape Unscraped Broadcasts

```bash
rake scrape:unscraped_broadcasts [BROADCAST_COUNT=5] [THROTTLE_SECS=1] [PARALLEL_WORKERS=4] [SEQUENTIAL=true|false]
```

## 3. Scrape All Active Broadcasts

```bash
rake scrape:all_active_broadcasts [THROTTLE_SECS=1] [PARALLEL_WORKERS=4] [HOURLY_BY_AIR_DAY=true|false] [SCRAPE_INACTIVE=true|false]
```

For full documentation see `/docs/scraper_usage.md`

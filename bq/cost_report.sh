#!/usr/bin/env bash
# Cost snapshot: storage (BQ + GCS) and billed query processing. Metadata/JOBS views only (~10 MB minimum billing each).
cd ~/projects/coldchain-pipeline
P=fruit-packing-plant-simulator; O=logs/cost_report.txt; : > $O
q(){ bq query --use_legacy_sql=false --format=pretty --max_rows=200 "$1" 2>&1 | grep -v Waiting | tee -a $O; }
echo "== BigQuery storage by dataset (logical; long-term = tables untouched >90 days)" | tee -a $O
for ds in coldchain_raw coldchain_dev; do
q "select '$ds' ds, count(*) n_tables, round(sum(size_bytes)/pow(1024,3),1) gib, round(sum(if(last_modified_time < unix_millis(timestamp_sub(current_timestamp(), interval 90 day)), size_bytes, 0))/pow(1024,3),1) gib_long_term, round(sum(size_bytes)/pow(1024,3)*0.02,2) usd_month_if_all_active from \`$P.$ds.__TABLES__\` where type=1"
done
echo "== largest tables" | tee -a $O
q "select dataset_id, table_id, round(size_bytes/pow(1024,3),1) gib, row_count from (select * from \`$P.coldchain_raw.__TABLES__\` union all select * from \`$P.coldchain_dev.__TABLES__\`) order by size_bytes desc limit 12"
echo "== GCS" | tee -a $O
gsutil du -s -h $(gsutil ls 2>/dev/null) 2>&1 | tee -a $O
echo "== billed query processing per day, last 30 days (on-demand \$6.25/TiB)" | tee -a $O
q "select date(creation_time, 'America/Sao_Paulo') day, count(*) jobs, round(sum(total_bytes_billed)/pow(1024,4),3) tib_billed, round(sum(total_bytes_billed)/pow(1024,4)*6.25,2) usd from \`region-us\`.INFORMATION_SCHEMA.JOBS_BY_PROJECT where creation_time >= timestamp_sub(current_timestamp(), interval 30 day) and job_type='QUERY' group by 1 order by 1"
echo "== billed totals: last 30 days and all retained history (180 days)" | tee -a $O
q "select round(sum(if(creation_time >= timestamp_sub(current_timestamp(), interval 30 day), total_bytes_billed, 0))/pow(1024,4)*6.25,2) usd_30d, round(sum(total_bytes_billed)/pow(1024,4)*6.25,2) usd_180d, round(sum(total_bytes_billed)/pow(1024,4),2) tib_180d, min(date(creation_time)) since from \`region-us\`.INFORMATION_SCHEMA.JOBS_BY_PROJECT where job_type='QUERY'"
echo "== tonight's testing, since 20:30 local" | tee -a $O
q "select round(sum(total_bytes_billed)/pow(1024,3),1) gib_billed, round(sum(total_bytes_billed)/pow(1024,4)*6.25,2) usd from \`region-us\`.INFORMATION_SCHEMA.JOBS_BY_PROJECT where creation_time >= timestamp('2026-12-11 23:30:00') and job_type='QUERY'"

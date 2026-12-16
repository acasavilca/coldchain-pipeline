#!/usr/bin/env bash

gcloud run deploy evidence-dashboard --source . \
  --region us-central1 \
  --service-account evidence-dashboard@fruit-packing-plant-simulator.iam.gserviceaccount.com \
  --allow-unauthenticated --max-instances 1 --memory 1Gi \
  --set-env-vars EVIDENCE_AUTH_DISABLED=true,EVIDENCE_TELEMETRY_DISABLED=true

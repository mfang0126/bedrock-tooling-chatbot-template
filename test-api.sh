#!/usr/bin/env bash
set -euo pipefail

# Read deployment info
if [[ ! -f "deployment-info.json" ]]; then
  echo "Error: deployment-info.json not found"
  exit 1
fi

API_URL=$(jq -r '.apiUrl' deployment-info.json)
FRONTEND_URL=$(jq -r '.frontendUrl' deployment-info.json)

echo "Testing AWS Chatbot Deployment"
echo "==============================="
echo ""
echo "API URL: $API_URL"
echo "Frontend URL: $FRONTEND_URL"
echo ""

# Test API with a simple message
echo "Testing API with POST request..."
curl -X POST \
  -H "Content-Type: application/json" \
  -H "Origin: http://example.com" \
  -d '{"message":"Hello"}' \
  "$API_URL" \
  -v 2>&1 | grep -E "(HTTP/|access-control|< )" | head -20

echo ""
echo "If you see 'access-control-allow-origin: *' in the headers above, CORS is working!"
echo ""
echo "Open the frontend URL in your browser to test:"
echo "$FRONTEND_URL"

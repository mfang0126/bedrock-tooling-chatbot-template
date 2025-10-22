#!/usr/bin/env bash
set -euo pipefail

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

echo "AWS Chatbot Knowledge Base S3 Bucket Cleanup"
echo "============================================="
echo ""

# List all knowledge base buckets
echo -e "${YELLOW}Finding knowledge base buckets...${NC}"
BUCKETS=$(aws s3 ls | grep "aws-chatbot-knowledge-" | awk '{print $3}')

if [[ -z "${BUCKETS}" ]]; then
  echo -e "${GREEN}No knowledge base buckets found to clean up.${NC}"
  exit 0
fi

echo "Found the following buckets:"
echo "${BUCKETS}"
echo ""

read -rp "Do you want to delete ALL these buckets? (yes/NO): " CONFIRM

if [[ "${CONFIRM}" != "yes" ]]; then
  echo "Cleanup cancelled."
  exit 0
fi

echo ""
echo -e "${YELLOW}Deleting buckets...${NC}"

# Delete each bucket
for BUCKET in ${BUCKETS}; do
  echo -e "  Deleting bucket: ${BUCKET}"

  # Empty the bucket first (remove all objects)
  aws s3 rm "s3://${BUCKET}" --recursive 2>/dev/null || true

  # Delete the bucket
  aws s3 rb "s3://${BUCKET}" 2>/dev/null && \
    echo -e "    ${GREEN}✓ Deleted${NC}" || \
    echo -e "    ${RED}✗ Failed${NC}"
done

echo ""
echo -e "${GREEN}Cleanup complete!${NC}"
echo ""
echo "Remaining buckets:"
aws s3 ls | grep "aws-chatbot" || echo "  (none)"

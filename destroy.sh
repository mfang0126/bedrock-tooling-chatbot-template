#!/usr/bin/env bash
set -euo pipefail

echo "⚠️  This script deletes the AWS resources created by deploy.sh."
echo "    Make sure you pass in the exact identifiers that were printed after deployment."
echo ""

REGION=${REGION:-"ap-southeast-2"}
FUNCTION_NAME=${FUNCTION_NAME:-"aws-chatbot-handler"}
ROLE_NAME=${ROLE_NAME:-"aws-chatbot-lambda-role"}
API_ID=${API_ID:-""}
FRONTEND_BUCKET=${FRONTEND_BUCKET:-""}
KB_BUCKET=${KB_BUCKET:-""}

read -rp "API ID (e.g. a1b2c3d4e5): " API_ID_INPUT
API_ID=${API_ID_INPUT:-$API_ID}

read -rp "Frontend S3 bucket name: " FRONTEND_BUCKET_INPUT
FRONTEND_BUCKET=${FRONTEND_BUCKET_INPUT:-$FRONTEND_BUCKET}

read -rp "Knowledge-docs S3 bucket name: " KB_BUCKET_INPUT
KB_BUCKET=${KB_BUCKET_INPUT:-$KB_BUCKET}

echo ""
cat <<EOF
Region:          ${REGION}
Lambda function: ${FUNCTION_NAME}
IAM role:        ${ROLE_NAME}
API ID:          ${API_ID}
Frontend bucket: ${FRONTEND_BUCKET}
KB bucket:       ${KB_BUCKET}
EOF

read -rp "Proceed with deletion? (y/N): " CONFIRM
if [[ "${CONFIRM}" != "y" && "${CONFIRM}" != "Y" ]]; then
  echo "Aborted."
  exit 0
fi

if [[ -n "${API_ID}" ]]; then
  echo "Deleting API Gateway ${API_ID}..."
  aws apigatewayv2 delete-api --api-id "${API_ID}" --region "${REGION}" >/dev/null 2>&1 || echo "API ${API_ID} already removed."
fi

echo "Deleting Lambda function ${FUNCTION_NAME}..."
aws lambda delete-function --function-name "${FUNCTION_NAME}" --region "${REGION}" >/dev/null 2>&1 || echo "Lambda ${FUNCTION_NAME} already removed."

echo "Detaching policies from IAM role ${ROLE_NAME}..."
aws iam detach-role-policy --role-name "${ROLE_NAME}" --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole >/dev/null 2>&1 || true
aws iam detach-role-policy --role-name "${ROLE_NAME}" --policy-arn arn:aws:iam::aws:policy/AmazonBedrockFullAccess >/dev/null 2>&1 || true

echo "Deleting inline Bedrock policy from IAM role ${ROLE_NAME}..."
aws iam delete-role-policy --role-name "${ROLE_NAME}" --policy-name "${ROLE_NAME}-bedrock-access" >/dev/null 2>&1 || true

echo "Deleting IAM role ${ROLE_NAME}..."
aws iam delete-role --role-name "${ROLE_NAME}" >/dev/null 2>&1 || echo "Role ${ROLE_NAME} already removed."

if [[ -n "${FRONTEND_BUCKET}" ]]; then
  echo "Removing frontend bucket s3://${FRONTEND_BUCKET}..."
  aws s3 rb "s3://${FRONTEND_BUCKET}" --force >/dev/null 2>&1 || echo "Bucket ${FRONTEND_BUCKET} already removed."
fi

if [[ -n "${KB_BUCKET}" ]]; then
  echo "Removing knowledge-docs bucket s3://${KB_BUCKET}..."
  aws s3 rb "s3://${KB_BUCKET}" --force >/dev/null 2>&1 || echo "Bucket ${KB_BUCKET} already removed."
fi

echo "Removing CloudWatch log group (if present)..."
aws logs delete-log-group --log-group-name "/aws/lambda/${FUNCTION_NAME}" --region "${REGION}" >/dev/null 2>&1 || true

cat <<'EOF'

✅ Cleanup complete for scripted resources.

Still to do manually (if applicable):
- Delete the Bedrock Knowledge Base from the AWS console.
- Remove any vector store or additional IAM policies you may have added.
EOF

#!/usr/bin/env bash
set -euo pipefail

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

REGION=${REGION:-"ap-southeast-2"}
FUNCTION_NAME=${FUNCTION_NAME:-"aws-chatbot-handler"}
ROLE_NAME=${ROLE_NAME:-"aws-chatbot-lambda-role"}
API_NAME=${API_NAME:-"aws-chatbot-http-api"}
FRONTEND_BUCKET=${FRONTEND_BUCKET:-"aws-chatbot-frontend-$(date +%s)"}
KB_BUCKET=${KB_BUCKET:-"aws-chatbot-knowledge-$(date +%s)"}
KB_ID=${KB_ID:-""}  # Can be set via environment to skip manual step
API_BASE_URL=${API_BASE_URL:-"https://jsonplaceholder.typicode.com/"}
API_TOKEN=${API_TOKEN:-""}
MODEL_ID=${MODEL_ID:-"anthropic.claude-3-sonnet-20240229-v1:0"}

echo "Deploying AWS Knowledge-Base Chatbot to ${REGION}..."

# Validate prerequisites
echo -e "\n${YELLOW}Validating prerequisites...${NC}"

if [[ ! -d "knowledge-docs" ]] || [[ -z "$(ls -A knowledge-docs 2>/dev/null)" ]]; then
  echo -e "${YELLOW}Warning: knowledge-docs/ is empty or missing${NC}"
  read -rp "Continue anyway? (y/N): " CONTINUE
  if [[ "${CONTINUE}" != "y" ]] && [[ "${CONTINUE}" != "Y" ]]; then
    exit 1
  fi
fi

# Build using build script if it exists, otherwise build manually
if [[ -x "./build.sh" ]]; then
  echo -e "\n${YELLOW}Running build script...${NC}"
  ./build.sh
else
  echo -e "\n${YELLOW}Building manually...${NC}"

  echo "Building backend Lambda bundle..."
  pushd backend >/dev/null
  npm install
  npm run build
  zip -j ../function.zip dist/index.js >/dev/null
  popd >/dev/null

  echo "Building frontend..."
  pushd frontend >/dev/null
  npm install
  npm run build
  popd >/dev/null
fi

# Verify build artifacts
if [[ ! -f "function.zip" ]]; then
  echo -e "${RED}Error: Backend build failed - function.zip not found${NC}"
  exit 1
fi

if [[ ! -d "frontend/dist" ]] || [[ ! -f "frontend/dist/index.html" ]]; then
  echo -e "${RED}Error: Frontend build failed - frontend/dist/index.html not found${NC}"
  exit 1
fi

echo -e "${GREEN}✓ Build artifacts verified${NC}"

# Step 1: Prepare knowledge base bucket
echo -e "\n${YELLOW}1. Preparing knowledge base bucket: ${KB_BUCKET}${NC}"
if aws s3 ls "s3://${KB_BUCKET}" 2>/dev/null; then
  echo "Knowledge base bucket already exists, syncing files..."
else
  aws s3 mb "s3://${KB_BUCKET}" --region "${REGION}"
fi
aws s3 sync knowledge-docs/ "s3://${KB_BUCKET}/"
echo -e "${GREEN}✓ Knowledge base bucket ready${NC}"

# Check if KB_ID is already set (from environment or previous deployment)
if [[ -z "${KB_ID}" ]]; then
  cat <<EOF

⚠️  Manual step required:
    1. Open the Amazon Bedrock console.
    2. Create a Knowledge Base that points to s3://${KB_BUCKET}/.
    3. Choose an embeddings model and finish the wizard.
    4. Copy the Knowledge Base ID.

EOF

  read -rp "Enter the Knowledge Base ID: " KB_ID
  if [[ -z "${KB_ID}" ]]; then
    echo -e "${RED}Knowledge Base ID is required.${NC}"
    exit 1
  fi
else
  echo -e "${GREEN}Using Knowledge Base ID from environment: ${KB_ID}${NC}"
fi

# Step 2: Ensure IAM role
echo -e "\n${YELLOW}2. Ensuring IAM role ${ROLE_NAME}${NC}"

# Get account ID for ARN construction
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

aws iam create-role \
  --role-name "${ROLE_NAME}" \
  --assume-role-policy-document '{
    "Version": "2012-10-17",
    "Statement": [{
      "Effect": "Allow",
      "Principal": {"Service": "lambda.amazonaws.com"},
      "Action": "sts:AssumeRole"
    }]
  }' >/dev/null 2>&1 || echo "IAM role already exists."

aws iam attach-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole >/dev/null 2>&1 || true

BEDROCK_INLINE_POLICY=$(cat <<'POLICY'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "bedrock:InvokeModel",
        "bedrock:InvokeModelWithResponseStream",
        "bedrock:Retrieve",
        "bedrock:InvokeAgent",
        "bedrock:InvokeAgentWithResponseStream"
      ],
      "Resource": "*"
    }
  ]
}
POLICY
)

aws iam put-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-name "${ROLE_NAME}-bedrock-access" \
  --policy-document "${BEDROCK_INLINE_POLICY}" >/dev/null || true

# Get IAM role ARN (construct manually since we may not have GetRole permission)
echo "Retrieving IAM role ARN..."

# Try to get role ARN with timeout, but don't rely on it
ROLE_ARN=""
if command -v timeout &> /dev/null; then
  # Linux/GNU timeout
  ROLE_ARN=$(timeout 5 aws iam get-role --role-name "${ROLE_NAME}" --query "Role.Arn" --output text 2>/dev/null || echo "")
elif command -v gtimeout &> /dev/null; then
  # macOS with coreutils (brew install coreutils)
  ROLE_ARN=$(gtimeout 5 aws iam get-role --role-name "${ROLE_NAME}" --query "Role.Arn" --output text 2>/dev/null || echo "")
fi

# If we couldn't get the ARN or don't have timeout command, construct it manually
if [[ -z "${ROLE_ARN}" ]] || [[ "${ROLE_ARN}" != arn:* ]]; then
  echo -e "${YELLOW}Constructing IAM role ARN manually (GetRole permission not available or timed out)...${NC}"
  ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"
  echo -e "${YELLOW}Using constructed ARN: ${ROLE_ARN}${NC}"
fi

echo -e "${GREEN}✓ IAM role ready: ${ROLE_ARN}${NC}"

# Prepare environment variables (use BEDROCK_REGION instead of AWS_REGION which is reserved)
LAM_ENV="Variables={KB_ID=${KB_ID},BEDROCK_REGION=${REGION},API_BASE_URL=${API_BASE_URL},MODEL_ID=${MODEL_ID}}"
if [[ -n "${API_TOKEN}" ]]; then
  LAM_ENV="Variables={KB_ID=${KB_ID},BEDROCK_REGION=${REGION},API_BASE_URL=${API_BASE_URL},MODEL_ID=${MODEL_ID},API_TOKEN=${API_TOKEN}}"
fi

# Step 3: Create or update Lambda function
echo -e "\n${YELLOW}3. Creating or updating Lambda function ${FUNCTION_NAME}${NC}"
if aws lambda get-function --function-name "${FUNCTION_NAME}" --region "${REGION}" >/dev/null 2>&1; then
  echo "Updating existing Lambda function..."
  aws lambda update-function-code \
    --function-name "${FUNCTION_NAME}" \
    --zip-file fileb://function.zip \
    --region "${REGION}" >/dev/null

  aws lambda wait function-updated --function-name "${FUNCTION_NAME}" --region "${REGION}"

  aws lambda update-function-configuration \
    --function-name "${FUNCTION_NAME}" \
    --environment "${LAM_ENV}" \
    --timeout 30 \
    --memory-size 512 \
    --region "${REGION}" >/dev/null
else
  echo "Creating new Lambda function..."
  aws lambda create-function \
    --function-name "${FUNCTION_NAME}" \
    --runtime nodejs20.x \
    --handler index.handler \
    --zip-file fileb://function.zip \
    --role "${ROLE_ARN}" \
    --timeout 30 \
    --memory-size 512 \
    --environment "${LAM_ENV}" \
    --region "${REGION}" >/dev/null
fi

aws lambda wait function-updated --function-name "${FUNCTION_NAME}" --region "${REGION}"
echo -e "${GREEN}✓ Lambda function ready${NC}"

# Step 4: Create or update HTTP API
echo -e "\n${YELLOW}4. Creating or updating HTTP API ${API_NAME}${NC}"

EXISTING_API_ID=$(aws apigatewayv2 get-apis \
  --region "${REGION}" \
  --query "Items[?Name=='${API_NAME}'].ApiId" \
  --output text 2>/dev/null || echo "")

if [[ -n "${EXISTING_API_ID}" ]]; then
  API_ID="${EXISTING_API_ID}"
  echo "Using existing API: ${API_ID}"

  # Update API target
  aws apigatewayv2 update-api \
    --api-id "${API_ID}" \
    --target "arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:${FUNCTION_NAME}" \
    --region "${REGION}" >/dev/null 2>&1 || true
else
  API_ID=$(aws apigatewayv2 create-api \
    --name "${API_NAME}" \
    --protocol-type HTTP \
    --target "arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:${FUNCTION_NAME}" \
    --region "${REGION}" \
    --query "ApiId" \
    --output text)
  echo "Created new API: ${API_ID}"
fi

# Configure CORS
echo "Configuring CORS..."
aws apigatewayv2 update-api \
  --api-id "${API_ID}" \
  --cors-configuration "AllowOrigins=*,AllowMethods=POST,OPTIONS,AllowHeaders=content-type" \
  --region "${REGION}" >/dev/null

# Add Lambda invoke permission
aws lambda add-permission \
  --function-name "${FUNCTION_NAME}" \
  --statement-id "AllowInvokeFromApiGateway" \
  --action "lambda:InvokeFunction" \
  --principal apigateway.amazonaws.com \
  --source-arn "arn:aws:execute-api:${REGION}:${ACCOUNT_ID}:${API_ID}/*" \
  --region "${REGION}" >/dev/null 2>&1 || echo "Lambda invoke permission already exists."

API_URL="https://${API_ID}.execute-api.${REGION}.amazonaws.com"
echo -e "${GREEN}✓ API endpoint ready: ${API_URL}${NC}"

# Step 5: Deploy frontend
echo -e "\n${YELLOW}5. Deploying frontend to S3 bucket ${FRONTEND_BUCKET}${NC}"

# Rebuild frontend with API URL
pushd frontend >/dev/null
echo "Building frontend with API endpoint..."
VITE_API_URL="${API_URL}" npm run build
popd >/dev/null

# Create or use existing bucket
if aws s3 ls "s3://${FRONTEND_BUCKET}" 2>/dev/null; then
  echo "Frontend bucket already exists, updating files..."
else
  aws s3 mb "s3://${FRONTEND_BUCKET}" --region "${REGION}"
fi

# Sync files without ACL
aws s3 sync frontend/dist/ "s3://${FRONTEND_BUCKET}/"

# Configure static website hosting
aws s3 website "s3://${FRONTEND_BUCKET}" \
  --index-document index.html \
  --error-document index.html

# Disable Block Public Access to allow public bucket policy
echo "Disabling Block Public Access..."
aws s3api delete-public-access-block --bucket "${FRONTEND_BUCKET}" 2>/dev/null || true

# Set bucket policy for public access
BUCKET_POLICY=$(cat <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [{
    "Sid": "PublicReadGetObject",
    "Effect": "Allow",
    "Principal": "*",
    "Action": "s3:GetObject",
    "Resource": "arn:aws:s3:::${FRONTEND_BUCKET}/*"
  }]
}
POLICY
)

echo "Setting public bucket policy..."
echo "${BUCKET_POLICY}" | aws s3api put-bucket-policy \
  --bucket "${FRONTEND_BUCKET}" \
  --policy file:///dev/stdin 2>/dev/null && \
  echo -e "${GREEN}✓ Bucket is now publicly accessible${NC}" || \
  echo -e "${RED}Error: Could not set public bucket policy${NC}"

FRONTEND_URL="http://${FRONTEND_BUCKET}.s3-website-${REGION}.amazonaws.com"
echo -e "${GREEN}✓ Frontend deployed${NC}"

# Save deployment info
echo -e "\n${YELLOW}Saving deployment info...${NC}"
cat > deployment-info.json <<EOF
{
  "region": "${REGION}",
  "functionName": "${FUNCTION_NAME}",
  "roleName": "${ROLE_NAME}",
  "apiId": "${API_ID}",
  "apiName": "${API_NAME}",
  "apiUrl": "${API_URL}",
  "frontendBucket": "${FRONTEND_BUCKET}",
  "frontendUrl": "${FRONTEND_URL}",
  "kbBucket": "${KB_BUCKET}",
  "kbId": "${KB_ID}",
  "modelId": "${MODEL_ID}",
  "deployedAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
echo -e "${GREEN}✓ Deployment info saved to deployment-info.json${NC}"

echo ""
echo -e "${GREEN}════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}✅ Deployment complete!${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "Frontend URL:  ${GREEN}${FRONTEND_URL}${NC}"
echo -e "API URL:       ${GREEN}${API_URL}${NC}"
echo -e "KB Bucket:     s3://${KB_BUCKET}/"
echo ""
echo -e "Deployment details saved to: ${GREEN}deployment-info.json${NC}"
echo ""
echo -e "${YELLOW}Next steps:${NC}"
echo "1. Open the frontend URL in your browser"
echo "2. Test the chatbot with: 'Help me check the customer record for user 1'"
echo "3. When done, run ./destroy.sh to clean up resources"
echo ""

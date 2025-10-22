# Deploy Script - Changes Summary

## Overview
Complete rewrite of `deploy.sh` with all critical and high-priority fixes applied.

**Backup:** Original script saved as `deploy.sh.backup`

---

## ✅ Critical Fixes Applied

### 1. Fixed Lambda Handler Path (Line 155)
**Before:**
```bash
--handler dist/index.handler \
```

**After:**
```bash
--handler index.handler \
```

**Reason:** Zip file uses `-j` flag (junk paths), so handler should reference the actual file in the zip.

---

### 2. Added CORS Configuration (Lines 197-202)
**New Code:**
```bash
# Configure CORS
echo "Configuring CORS..."
aws apigatewayv2 update-api \
  --api-id "${API_ID}" \
  --cors-configuration "AllowOrigins=*,AllowMethods=POST,OPTIONS,AllowHeaders=content-type" \
  --region "${REGION}" >/dev/null
```

**Reason:** Frontend on S3 requires CORS to call API Gateway from different origin.

---

### 3. Environment Variables Updated on Redeployment (Lines 144-149)
**New Code:**
```bash
aws lambda update-function-configuration \
  --function-name "${FUNCTION_NAME}" \
  --environment "${LAM_ENV}" \
  --timeout 30 \
  --memory-size 512 \
  --region "${REGION}" >/dev/null
```

**Reason:** Changes to KB_ID or other env vars now apply on redeployment.

---

## ✅ High-Priority Fixes Applied

### 4. Bucket Policy Instead of ACL (Lines 240-258)
**Before:**
```bash
aws s3 sync frontend/dist/ "s3://${FRONTEND_BUCKET}/" --acl public-read
```

**After:**
```bash
# Sync without ACL
aws s3 sync frontend/dist/ "s3://${FRONTEND_BUCKET}/"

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

echo "${BUCKET_POLICY}" | aws s3api put-bucket-policy \
  --bucket "${FRONTEND_BUCKET}" \
  --policy file:///dev/stdin 2>/dev/null || \
  echo -e "${YELLOW}Warning: Could not set public bucket policy.${NC}"
```

**Reason:** ACLs fail with Block Public Access enabled (AWS best practice).

---

### 5. Handle Existing API Gateway (Lines 172-195)
**New Code:**
```bash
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
  API_ID=$(aws apigatewayv2 create-api ...)
  echo "Created new API: ${API_ID}"
fi
```

**Reason:** Prevents duplicate APIs on redeployment.

---

## ✅ Medium-Priority Improvements

### 6. Better IAM Role Propagation (Lines 113-125)
**Before:**
```bash
sleep 8
```

**After:**
```bash
echo "Waiting for IAM role to propagate..."
RETRY_COUNT=0
MAX_RETRIES=15
until ROLE_ARN=$(aws iam get-role --role-name "${ROLE_NAME}" --query "Role.Arn" --output text 2>/dev/null); do
  RETRY_COUNT=$((RETRY_COUNT + 1))
  if [[ $RETRY_COUNT -ge $MAX_RETRIES ]]; then
    echo -e "${RED}IAM role propagation timeout${NC}"
    exit 1
  fi
  sleep 2
done
```

**Reason:** Eliminates race conditions with retry logic.

---

### 7. Build Verification (Lines 53-64)
**New Code:**
```bash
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
```

**Reason:** Fail early if builds incomplete.

---

### 8. Knowledge Docs Validation (Lines 24-30)
**New Code:**
```bash
if [[ ! -d "knowledge-docs" ]] || [[ -z "$(ls -A knowledge-docs 2>/dev/null)" ]]; then
  echo -e "${YELLOW}Warning: knowledge-docs/ is empty or missing${NC}"
  read -rp "Continue anyway? (y/N): " CONTINUE
  if [[ "${CONTINUE}" != "y" ]] && [[ "${CONTINUE}" != "Y" ]]; then
    exit 1
  fi
fi
```

**Reason:** Warn about empty knowledge base.

---

## 🎨 Additional Enhancements

### Color-Coded Output
- Green for success messages
- Yellow for warnings/in-progress
- Red for errors
- Improved visual clarity

### Better Progress Indicators
```bash
echo -e "${GREEN}✓ Build artifacts verified${NC}"
echo -e "${GREEN}✓ Knowledge base bucket ready${NC}"
echo -e "${GREEN}✓ IAM role ready: ${ROLE_ARN}${NC}"
echo -e "${GREEN}✓ Lambda function ready${NC}"
echo -e "${GREEN}✓ API endpoint ready: ${API_URL}${NC}"
echo -e "${GREEN}✓ Frontend deployed${NC}"
```

### Deployment Info JSON (Lines 263-280)
**New Feature:**
```json
{
  "region": "ap-southeast-2",
  "functionName": "aws-chatbot-handler",
  "roleName": "aws-chatbot-lambda-role",
  "apiId": "abc123",
  "apiName": "aws-chatbot-http-api",
  "apiUrl": "https://abc123.execute-api.ap-southeast-2.amazonaws.com",
  "frontendBucket": "aws-chatbot-frontend-1234567890",
  "frontendUrl": "http://aws-chatbot-frontend-1234567890.s3-website-ap-southeast-2.amazonaws.com",
  "kbBucket": "aws-chatbot-knowledge-1234567890",
  "kbId": "KB123456",
  "deployedAt": "2025-10-22T12:34:56Z"
}
```

**Reason:** Makes cleanup easier, provides deployment reference.

### Integration with build.sh (Lines 32-51)
- Calls `./build.sh` if available
- Falls back to manual build
- Consistent build process

### Better Error Handling
- More descriptive error messages
- Exit codes for all failure paths
- Graceful fallbacks where appropriate

---

## Testing Checklist

Before deploying to AWS, verify:

- [ ] Syntax check passed (`bash -n deploy.sh`)
- [ ] Build script exists and is executable (`./build.sh --help`)
- [ ] AWS CLI configured (`aws sts get-caller-identity`)
- [ ] Bedrock access approved for Claude 3.5 Sonnet
- [ ] Knowledge docs directory has content

**Deployment command:**
```bash
./deploy.sh
```

**Environment overrides (optional):**
```bash
export REGION=us-west-2
export API_BASE_URL=https://your-api.com/
export API_TOKEN=your-token
./deploy.sh
```

---

## Comparison: Before vs After

| Aspect | Original | Fixed |
|--------|----------|-------|
| Lambda Handler | ❌ Wrong path | ✅ Correct path |
| CORS | ❌ Missing | ✅ Configured |
| Env Vars Update | ❌ Code only | ✅ Code + Config |
| S3 Public Access | ⚠️ ACL (may fail) | ✅ Bucket Policy |
| API Redeployment | ⚠️ Creates duplicates | ✅ Reuses existing |
| IAM Propagation | ⚠️ Fixed 8s sleep | ✅ Retry loop |
| Build Verification | ❌ None | ✅ Full validation |
| Knowledge Docs Check | ❌ None | ✅ Validated |
| Deployment Info | ❌ None | ✅ JSON file |
| Output Quality | ⚠️ Basic | ✅ Color-coded |
| Idempotency | ⚠️ Partial | ✅ Full |

---

## Next Steps

1. **Review** the changes in `deploy.sh`
2. **Test** with `./deploy.sh` in AWS account
3. **Verify** deployment-info.json is created
4. **Update** destroy.sh to use deployment-info.json
5. **Consider** adding `--update` flag for non-interactive redeployment

## Rollback

If issues occur, restore original:
```bash
cp deploy.sh.backup deploy.sh
```

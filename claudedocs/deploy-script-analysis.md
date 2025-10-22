# Deploy Script Analysis and Issues

## Overview
Analysis of `/Users/mingfang/aws-chatbot/deploy.sh` identifying critical issues and recommended fixes.

---

## Critical Issues

### 1. ❌ Incorrect Lambda Handler Path (Line 74)
**Current:**
```bash
--handler dist/index.handler \
```

**Issue:** The zip file is created with `-j` flag (junk paths), so `dist/index.js` becomes `index.js` in the zip. Lambda handler format is `filename.exportedFunction`, so this should be `index.handler`, not `dist/index.handler`.

**Fix:**
```bash
--handler index.handler \
```

**Impact:** Lambda function will fail to invoke with "handler not found" error.

---

### 2. ❌ Missing CORS Configuration
**Issue:** HTTP API Gateway has no CORS configuration. Frontend hosted on S3 (different origin) will fail to call the API due to CORS policy.

**Fix:** Add CORS configuration after API creation:
```bash
aws apigatewayv2 update-api \
  --api-id "${API_ID}" \
  --cors-configuration "AllowOrigins=*,AllowMethods=POST,AllowHeaders=content-type" \
  --region "${REGION}"
```

**Impact:** Frontend API calls will fail with CORS errors in browser console.

---

### 3. ❌ Environment Variables Not Updated on Redeployment (Lines 81-84)
**Current:**
```bash
aws lambda update-function-code \
  --function-name "${FUNCTION_NAME}" \
  --zip-file fileb://function.zip \
  --region "${REGION}" >/dev/null
```

**Issue:** When function already exists, only code is updated but environment variables are not. If you change `KB_ID` or other env vars, they won't take effect.

**Fix:** Add environment update after code update:
```bash
aws lambda update-function-code \
  --function-name "${FUNCTION_NAME}" \
  --zip-file fileb://function.zip \
  --region "${REGION}" >/dev/null

aws lambda update-function-configuration \
  --function-name "${FUNCTION_NAME}" \
  --environment "${LAM_ENV}" \
  --region "${REGION}" >/dev/null
```

**Impact:** Configuration changes won't apply on redeployment, requiring manual console updates.

---

## High Priority Issues

### 4. ⚠️ S3 Public ACL May Fail (Line 118)
**Current:**
```bash
aws s3 sync frontend/dist/ "s3://${FRONTEND_BUCKET}/" --acl public-read
```

**Issue:** AWS best practice since 2022 is to enable "Block Public Access" by default. This will cause the `--acl public-read` to fail.

**Fix:** Use bucket policy instead:
```bash
# Sync without ACL
aws s3 sync frontend/dist/ "s3://${FRONTEND_BUCKET}/"

# Add bucket policy for public access
aws s3api put-bucket-policy --bucket "${FRONTEND_BUCKET}" --policy "{
  \"Version\": \"2012-10-17\",
  \"Statement\": [{
    \"Sid\": \"PublicReadGetObject\",
    \"Effect\": \"Allow\",
    \"Principal\": \"*\",
    \"Action\": \"s3:GetObject\",
    \"Resource\": \"arn:aws:s3:::${FRONTEND_BUCKET}/*\"
  }]
}"
```

**Impact:** Deployment may fail in AWS accounts with Block Public Access enabled.

---

### 5. ⚠️ API Gateway Already Exists Not Handled (Line 91-97)
**Issue:** If API with same name already exists, script will create a duplicate instead of updating.

**Fix:** Check if API exists first:
```bash
EXISTING_API_ID=$(aws apigatewayv2 get-apis \
  --region "${REGION}" \
  --query "Items[?Name=='${API_NAME}'].ApiId" \
  --output text)

if [[ -n "${EXISTING_API_ID}" ]]; then
  API_ID="${EXISTING_API_ID}"
  echo "Using existing API: ${API_ID}"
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
```

**Impact:** Multiple APIs created on redeployment, causing confusion and resource waste.

---

## Medium Priority Issues

### 6. 🔵 Hard-coded IAM Propagation Sleep (Line 62)
**Current:**
```bash
sleep 8
```

**Issue:** IAM role propagation time varies. 8 seconds might be too short (causing Lambda creation failure) or too long (wasting time).

**Fix:** Use retry loop with exponential backoff:
```bash
echo "Waiting for IAM role to propagate..."
RETRY_COUNT=0
MAX_RETRIES=10
until aws iam get-role --role-name "${ROLE_NAME}" --query "Role.Arn" --output text >/dev/null 2>&1; do
  RETRY_COUNT=$((RETRY_COUNT + 1))
  if [[ $RETRY_COUNT -ge $MAX_RETRIES ]]; then
    echo "IAM role propagation timeout"
    exit 1
  fi
  sleep 2
done
```

**Impact:** Possible deployment failures due to race conditions.

---

### 7. 🔵 No Build Verification
**Issue:** Script doesn't verify that build outputs exist before attempting deployment.

**Fix:** Add verification after build:
```bash
if [[ ! -f "function.zip" ]]; then
  echo "Error: Backend build failed"
  exit 1
fi

if [[ ! -d "frontend/dist" ]] || [[ ! -f "frontend/dist/index.html" ]]; then
  echo "Error: Frontend build failed"
  exit 1
fi
```

**Impact:** Deployment proceeds with missing/corrupted artifacts, causing failures later.

---

### 8. 🔵 Knowledge Docs Directory Not Validated
**Issue:** No check if `knowledge-docs/` exists or contains files before S3 sync.

**Fix:**
```bash
if [[ ! -d "knowledge-docs" ]] || [[ -z "$(ls -A knowledge-docs)" ]]; then
  echo "Warning: knowledge-docs/ is empty or missing"
  read -rp "Continue anyway? (y/N): " CONTINUE
  if [[ "${CONTINUE}" != "y" ]]; then
    exit 1
  fi
fi
```

**Impact:** Empty knowledge base created, wasting resources.

---

## Recommendations

### Suggested Improvements

1. **Use build.sh**: Call `./build.sh` instead of inline build commands
2. **Add --update flag**: Skip prompts on redeployment
3. **Better error messages**: Add context to error outputs
4. **Idempotency**: Make script fully idempotent for safe reruns
5. **Output JSON**: Save deployment info to `deployment-info.json` for destroy script
6. **Health check**: Verify Lambda/API Gateway work after deployment

### Example Fixed Deploy Flow
```bash
#!/usr/bin/env bash
set -euo pipefail

# 1. Validate prerequisites
# 2. Run ./build.sh
# 3. Create/update infrastructure (idempotent)
# 4. Verify deployments
# 5. Output deployment info to JSON
# 6. Run smoke tests
```

---

## Summary

**Critical Issues (Must Fix):**
- Handler path: `dist/index.handler` → `index.handler`
- Add CORS configuration
- Update environment variables on redeployment

**High Priority (Should Fix):**
- S3 public access via bucket policy, not ACL
- Handle existing API Gateway gracefully

**Medium Priority (Nice to Have):**
- Better IAM propagation handling
- Build verification
- Input validation

**Overall Assessment:**
Script will likely fail on first deployment due to handler path issue and CORS missing. After fixing critical issues, it should work but may have reliability problems on redeployments.

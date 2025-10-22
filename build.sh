#!/usr/bin/env bash
set -euo pipefail

# Colors for output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# Parse command line arguments
BACKEND_ONLY=false
FRONTEND_ONLY=false
CLEAN_ONLY=false

while [[ $# -gt 0 ]]; do
  case $1 in
    --backend-only)
      BACKEND_ONLY=true
      shift
      ;;
    --frontend-only)
      FRONTEND_ONLY=true
      shift
      ;;
    --clean-only)
      CLEAN_ONLY=true
      shift
      ;;
    --help)
      echo "Usage: ./build.sh [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  --backend-only    Build only the backend Lambda function"
      echo "  --frontend-only   Build only the frontend React app"
      echo "  --clean-only      Clean build artifacts without rebuilding"
      echo "  --help           Show this help message"
      exit 0
      ;;
    *)
      echo -e "${RED}Unknown option: $1${NC}"
      echo "Use --help for usage information"
      exit 1
      ;;
  esac
done

# Set build targets based on flags
if [[ "$BACKEND_ONLY" == true ]] && [[ "$FRONTEND_ONLY" == true ]]; then
  echo -e "${RED}Error: Cannot specify both --backend-only and --frontend-only${NC}"
  exit 1
fi

BUILD_BACKEND=true
BUILD_FRONTEND=true

if [[ "$BACKEND_ONLY" == true ]]; then
  BUILD_FRONTEND=false
fi

if [[ "$FRONTEND_ONLY" == true ]]; then
  BUILD_BACKEND=false
fi

echo "AWS Chatbot Build Script"
echo "========================"

# Validate prerequisites
echo -e "\n${YELLOW}Checking prerequisites...${NC}"

if ! command -v node &> /dev/null; then
  echo -e "${RED}Error: Node.js not found. Please install Node.js 20+${NC}"
  exit 1
fi

NODE_VERSION=$(node --version | cut -d'v' -f2 | cut -d'.' -f1)
if [[ "$NODE_VERSION" -lt 20 ]]; then
  echo -e "${RED}Error: Node.js version 20+ required (found: $(node --version))${NC}"
  exit 1
fi
echo -e "${GREEN}✓ Node.js $(node --version)${NC}"

if ! command -v npm &> /dev/null; then
  echo -e "${RED}Error: npm not found${NC}"
  exit 1
fi
echo -e "${GREEN}✓ npm $(npm --version)${NC}"

# Clean previous builds
echo -e "\n${YELLOW}Cleaning previous builds...${NC}"

if [[ "$BUILD_BACKEND" == true ]] || [[ "$CLEAN_ONLY" == true ]]; then
  rm -rf backend/dist
  rm -f function.zip
  echo -e "${GREEN}✓ Cleaned backend artifacts${NC}"
fi

if [[ "$BUILD_FRONTEND" == true ]] || [[ "$CLEAN_ONLY" == true ]]; then
  rm -rf frontend/dist
  echo -e "${GREEN}✓ Cleaned frontend artifacts${NC}"
fi

if [[ "$CLEAN_ONLY" == true ]]; then
  echo -e "\n${GREEN}Clean complete!${NC}"
  exit 0
fi

# Build backend
if [[ "$BUILD_BACKEND" == true ]]; then
  echo -e "\n${YELLOW}Building backend Lambda function...${NC}"

  pushd backend >/dev/null

  echo "  Installing dependencies..."
  npm install --silent

  echo "  Compiling TypeScript with esbuild..."
  npm run build

  if [[ ! -f "dist/index.js" ]]; then
    echo -e "${RED}Error: Backend build failed - dist/index.js not found${NC}"
    exit 1
  fi

  popd >/dev/null

  echo "  Creating Lambda deployment package..."
  zip -j function.zip backend/dist/index.js >/dev/null

  if [[ ! -f "function.zip" ]]; then
    echo -e "${RED}Error: Failed to create function.zip${NC}"
    exit 1
  fi

  ZIP_SIZE=$(du -h function.zip | cut -f1)
  echo -e "${GREEN}✓ Backend build complete (function.zip: ${ZIP_SIZE})${NC}"
fi

# Build frontend
if [[ "$BUILD_FRONTEND" == true ]]; then
  echo -e "\n${YELLOW}Building frontend React app...${NC}"

  pushd frontend >/dev/null

  echo "  Installing dependencies..."
  npm install --silent

  echo "  Running TypeScript checks and Vite build..."
  npm run build

  if [[ ! -d "dist" ]] || [[ ! -f "dist/index.html" ]]; then
    echo -e "${RED}Error: Frontend build failed - dist/index.html not found${NC}"
    exit 1
  fi

  popd >/dev/null

  DIST_SIZE=$(du -sh frontend/dist | cut -f1)
  echo -e "${GREEN}✓ Frontend build complete (dist: ${DIST_SIZE})${NC}"
fi

# Verify build artifacts
echo -e "\n${YELLOW}Verifying build artifacts...${NC}"

VERIFICATION_FAILED=false

if [[ "$BUILD_BACKEND" == true ]]; then
  if [[ -f "function.zip" ]] && [[ -f "backend/dist/index.js" ]]; then
    echo -e "${GREEN}✓ Backend artifacts present${NC}"
  else
    echo -e "${RED}✗ Backend artifacts missing${NC}"
    VERIFICATION_FAILED=true
  fi
fi

if [[ "$BUILD_FRONTEND" == true ]]; then
  if [[ -d "frontend/dist" ]] && [[ -f "frontend/dist/index.html" ]]; then
    echo -e "${GREEN}✓ Frontend artifacts present${NC}"
  else
    echo -e "${RED}✗ Frontend artifacts missing${NC}"
    VERIFICATION_FAILED=true
  fi
fi

if [[ "$VERIFICATION_FAILED" == true ]]; then
  echo -e "\n${RED}Build verification failed!${NC}"
  exit 1
fi

echo -e "\n${GREEN}════════════════════════════════${NC}"
echo -e "${GREEN}Build completed successfully!${NC}"
echo -e "${GREEN}════════════════════════════════${NC}"

if [[ "$BUILD_BACKEND" == true ]]; then
  echo -e "Backend: ${GREEN}function.zip${NC} ready for Lambda deployment"
fi

if [[ "$BUILD_FRONTEND" == true ]]; then
  echo -e "Frontend: ${GREEN}frontend/dist/${NC} ready for S3 upload"
fi

echo ""

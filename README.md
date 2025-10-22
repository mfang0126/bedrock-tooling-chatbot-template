# AWS Knowledge-Base Chatbot Example

This repository shows the latest lightweight pattern for building an Amazon Bedrock knowledge-base chatbot that can also call external REST APIs through tool use. It uses:

- **Backend** – a single AWS Lambda function written in TypeScript (`backend/handler.ts`) that:
  - Retrieves context from a Bedrock Knowledge Base.
  - Supports Anthropic Claude 3.5 tool use to decide when to fetch knowledge or hit REST endpoints.
  - Calls the public JSONPlaceholder API to demonstrate live data access (you can replace it with your own API).
- **Frontend** – a minimal React + Vite client (`frontend/`) that streams the conversation, knowledge sources, and API call logs.
- **Deployment Script** – `deploy.sh` automates bundling, provisioning the Lambda + HTTP API, and pushing the frontend to Amazon S3.

> Region defaults to **Sydney (`ap-southeast-2`)**. Adjust the `REGION` environment variable if you deploy elsewhere.

---

## Repository Layout

```
.
├── backend/               # Lambda source (TypeScript + esbuild)
│   ├── handler.ts
│   ├── package.json
│   └── tsconfig.json
├── frontend/              # React client powered by Vite
│   ├── index.html
│   ├── package.json
│   ├── tsconfig.json
│   ├── vite.config.ts
│   └── src/
│       ├── App.tsx
│       └── main.tsx
├── knowledge-docs/        # Drop your TXT/PDF/DOCX knowledge files here
│   └── README.md
├── deploy.sh              # Optional one-click deployment helper
├── destroy.sh             # Script to tear everything down
└── README.md
```

---

## Prerequisites

- AWS account with access to Bedrock, Lambda, API Gateway, S3, and IAM.
- Locally installed:
  - Node.js 20+
  - npm
  - AWS CLI v2 (`aws configure` already completed)
- Bedrock access approved for Anthropic Claude 3.5 Sonnet.

---

## Quick Start

1. **Clone & install**  
   ```bash
   git clone https://github.com/your-org/aws-chatbot-example.git
   cd aws-chatbot-example
   (cd backend && npm install)
   (cd frontend && npm install)
   ```
2. **Add knowledge docs** – keep the bundled `sample-product-faq.txt` or drop in your own files under `knowledge-docs/`.
3. **Deploy** – run `./deploy.sh`, paste the Bedrock Knowledge Base ID when prompted, and wait for the script to print the API + website URLs.
4. **Test** – open the published site and ask “Help me check the customer record for user 1.” The assistant should call JSONPlaceholder and return the data.
5. **Clean up** – when you’re done, execute `./destroy.sh` with the resource IDs from the deploy output so you don’t leave anything running.

---

## 1. Knowledge Base Documents

Add the files that should feed the knowledge base to `knowledge-docs/`. The deploy script syncs this folder to S3 and you will point Bedrock to it.

The repo ships with a sample FAQ (`knowledge-docs/sample-product-faq.txt`) so you can test retrieval immediately; drop in your own files when you are ready.

---

## 2. Lambda Backend (Tool-Aware Claude)

`backend/handler.ts` bundles both knowledge retrieval and REST API calls:

- **Tool definitions** – `retrieve_knowledge` hits the Bedrock Knowledge Base; `call_rest_api` accesses any REST endpoint (defaults to JSONPlaceholder’s `https://jsonplaceholder.typicode.com/`).
- **Conversation loop** – the Lambda repeatedly invokes Claude, fulfilling tool calls until the model returns a final answer.
- **Response payload** – returns the message, the top knowledge snippets, and the list of REST calls for auditing.

Environment variables needed by the Lambda:

| Variable        | Description                                                   |
|-----------------|---------------------------------------------------------------|
| `KB_ID`         | ID of your Bedrock Knowledge Base.                            |
| `BEDROCK_REGION`| Region where Bedrock/Lambda run (falls back to `AWS_REGION`). |
| `MODEL_ID`      | Foundation model to invoke (default: Claude 3 Sonnet 2024-02).|
| `API_BASE_URL`  | Base URL for REST calls (default: JSONPlaceholder).           |
| `API_TOKEN`     | Optional bearer token injected into REST requests.            |

Build command (run inside `backend/`):

```bash
npm install
npm run build
```

This produces `dist/index.js`, which the deployment script zips and uploads.

---

## 3. React Frontend

The Vite client in `frontend/` renders a simple chat UI that also shows:

- Knowledge snippets returned with the answer.
- Each REST API call Claude triggered (method, path, status, and payload).

Local development:

```bash
cd frontend
npm install
npm run dev
```

Set `VITE_API_URL` to point to your API Gateway endpoint when running locally (e.g., `VITE_API_URL=https://abc123.execute-api.ap-southeast-2.amazonaws.com npm run dev`).

---

## 4. Automated Deployment (Optional)

`deploy.sh` orchestrates the full deployment:

1. Uploads `knowledge-docs/` to a fresh S3 bucket.
2. Prompts you to create a Bedrock Knowledge Base pointing at that bucket.
3. Builds and zips the Lambda bundle with esbuild.
4. Creates/updates the Lambda function, IAM role, and HTTP API Gateway.
5. Builds the React frontend and publishes it to an S3 static website bucket.

The IAM role receives a trimmed inline policy that grants only the Bedrock runtime actions this sample uses (`InvokeModel`, `Retrieve`, `InvokeAgent`). Expand it if you introduce additional tools or services.

Usage:

```bash
chmod +x deploy.sh
./deploy.sh
```

Environment overrides (before running the script):

```bash
export REGION=us-west-2
export API_BASE_URL=https://jsonplaceholder.typicode.com/
export MODEL_ID=anthropic.claude-3-haiku-20240307-v1:0
export API_TOKEN=""  # optional
```

After completion, the script prints the API URL and static website URL.

---

## 5. Testing the Tool Flow

With `API_BASE_URL` left as JSONPlaceholder:

- Ask the assistant: “Help me check the customer record for user 1.”
- Claude should call `call_rest_api` with path `/users/1`.
- The frontend displays the API response alongside the answer.

Swap `API_BASE_URL` for your internal service to connect real customer data. Add additional tools inside `handler.ts` if you need other actions (e.g., submitting orders or updating tickets).

### JSONPlaceholder Quick Reference

- Docs: https://jsonplaceholder.typicode.com/guide/
- Base URL (used by default): `https://jsonplaceholder.typicode.com/`
- Sample paths you can try:
  - `GET /users/1` – mock customer profile
  - `GET /posts?userId=1` – posts by a given user
  - `POST /posts` with a JSON body – echoes a created record (great for testing write calls)
- Responses are static but perfect for verifying tool invocation and API logging without touching your real systems.

---

## 6. Cleanup

To clean up AWS resources created by the deployment script:

Run `./destroy.sh` and provide the API ID plus the two S3 bucket names that were printed after deployment. The script removes the API Gateway, Lambda function, IAM role, buckets, and CloudWatch logs. You’ll still need to delete the Bedrock Knowledge Base (and any vector store) manually in the console.

---

## At a Glance

- **Backend (`backend/handler.ts`)** – single Lambda that can retrieve from Bedrock Knowledge Bases and call arbitrary REST APIs via Claude tool use.
- **Frontend (`frontend/`)** – React + Vite chat UI that surfaces answers, knowledge snippets, and API call logs.
- **Deployment (`deploy.sh`)** – packages the app, provisions Lambda + HTTP API, and publishes the frontend to S3 with least-privilege Bedrock access.
- Configure Lambda environment variables (`KB_ID`, `BEDROCK_REGION`/`AWS_REGION`, `API_BASE_URL`, `MODEL_ID`, optional `API_TOKEN`) to plug in your own knowledge docs and services.

Swap the sample FAQ and API endpoint for your own content to turn this into a production-ready starter.

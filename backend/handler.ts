import {
  BedrockAgentRuntimeClient,
  RetrieveCommand,
} from "@aws-sdk/client-bedrock-agent-runtime";
import {
  BedrockRuntimeClient,
  InvokeModelCommand,
} from "@aws-sdk/client-bedrock-runtime";
import type { APIGatewayProxyEventV2, APIGatewayProxyResultV2 } from "aws-lambda";

const region = process.env.BEDROCK_REGION || process.env.AWS_REGION || "ap-southeast-2";
const knowledgeBaseId = process.env.KB_ID;
const apiBaseUrl = process.env.API_BASE_URL;
const apiToken = process.env.API_TOKEN;
const modelId =
  process.env.MODEL_ID ?? "anthropic.claude-3-sonnet-20240229-v1:0";

const agentClient = new BedrockAgentRuntimeClient({ region });
const bedrockClient = new BedrockRuntimeClient({ region });

type ToolCall = {
  id: string;
  name: string;
  input?: Record<string, unknown>;
};

type RetrievalRecord = {
  content?: Array<{ text?: string }>;
};

const tools = [
  {
    name: "retrieve_knowledge",
    description:
      "Use this tool to look up relevant excerpts from the knowledge base.",
    input_schema: {
      type: "object",
      properties: {
        query: {
          type: "string",
          description:
            "The user question or refinement phrase you want to search with.",
        },
      },
      required: ["query"],
    },
  },
  {
    name: "call_rest_api",
    description:
      "Call this tool to interact with the external REST API (read or write).",
    input_schema: {
      type: "object",
      properties: {
        path: {
          type: "string",
          description:
            "Relative path of the API endpoint, e.g. /users/1 or /posts.",
        },
        method: {
          type: "string",
          enum: ["GET", "POST", "PUT", "PATCH", "DELETE"],
          default: "GET",
        },
        body: {
          type: ["object", "null"],
          description: "Optional JSON payload for write operations.",
        },
        headers: {
          type: "object",
          additionalProperties: { type: "string" },
          description: "Optional additional headers. Authorization is injected.",
        },
      },
      required: ["path"],
    },
  },
];

const getKnowledgeContext = (records: RetrievalRecord[]): string => {
  return records
    .map((record) =>
      (record.content ?? [])
        .map((chunk) => chunk.text)
        .filter(Boolean)
        .join("\n")
    )
    .filter(Boolean)
    .join("\n\n");
};

const callKnowledgeBase = async (
  query: string
): Promise<{ context: string; sources: RetrievalRecord[] }> => {
  const response = await agentClient.send(
    new RetrieveCommand({
      knowledgeBaseId,
      retrievalQuery: { text: query },
      retrievalConfiguration: {
        vectorSearchConfiguration: { numberOfResults: 3 },
      },
    })
  );

  const sources = (response.retrievalResults ?? []).slice(0, 3);
  return {
    context: getKnowledgeContext(sources),
    sources,
  };
};

const callRestApi = async (input: Record<string, any>) => {
  if (!apiBaseUrl) {
    throw new Error("API_BASE_URL is not configured.");
  }

  const path = input.path;
  const method = (input.method || "GET").toString().toUpperCase();
  const allowed = ["GET", "POST", "PUT", "PATCH", "DELETE"];
  if (typeof path !== "string" || !path.startsWith("/")) {
    throw new Error("path must start with '/' for call_rest_api.");
  }
  if (!allowed.includes(method)) {
    throw new Error(`Unsupported method: ${method}`);
  }

  const url = new URL(path, apiBaseUrl).toString();
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    ...(input.headers as Record<string, string> | undefined),
  };

  if (apiToken) {
    headers.Authorization = `Bearer ${apiToken}`;
  }

  const init: RequestInit = { method, headers };
  if (input.body) {
    init.body = JSON.stringify(input.body);
  }

  const response = await fetch(url, init);
  const raw = await response.text();
  let data: unknown = raw;

  try {
    data = JSON.parse(raw);
  } catch {
    // leave as string
  }

  return {
    status: response.status,
    ok: response.ok,
    data,
    path,
    method,
  };
};

const buildPrompt = (question: string) => {
  return `You are an assistant that can answer questions by reading the knowledge base and, if needed, calling the REST API tool.

- Use retrieve_knowledge when you need context from the knowledge base.
- Use call_rest_api when the user needs live data.
- If you cannot find the answer, be honest.

User question: ${question}`;
};

export const handler = async (
  event: APIGatewayProxyEventV2
): Promise<APIGatewayProxyResultV2> => {
  // Handle CORS preflight OPTIONS request
  if (event.requestContext?.http?.method === "OPTIONS") {
    return {
      statusCode: 200,
      headers: {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Methods": "POST, OPTIONS",
        "Access-Control-Allow-Headers": "Content-Type",
        "Access-Control-Max-Age": "3600",
      },
      body: "",
    };
  }

  const rawBody = event.body
    ? event.isBase64Encoded
      ? Buffer.from(event.body, "base64").toString("utf8")
      : event.body
    : undefined;

  let message: string | undefined;
  try {
    message = rawBody ? JSON.parse(rawBody).message : undefined;
  } catch {
    return {
      statusCode: 400,
      headers: { "Access-Control-Allow-Origin": "*" },
      body: JSON.stringify({ error: "Body must be valid JSON." }),
    };
  }

  if (!message?.trim()) {
    return {
      statusCode: 400,
      headers: { "Access-Control-Allow-Origin": "*" },
      body: JSON.stringify({ error: "Message is required." }),
    };
  }

  if (!knowledgeBaseId) {
    return {
      statusCode: 500,
      headers: { "Access-Control-Allow-Origin": "*" },
      body: JSON.stringify({ error: "KB_ID environment variable is missing." }),
    };
  }

  const conversation: any[] = [
    {
      role: "user",
      content: [{ type: "text", text: buildPrompt(message) }],
    },
  ];

  let knowledgeSources: RetrievalRecord[] = [];
  const apiCalls: Array<Record<string, unknown>> = [];

  try {
    for (let turn = 0; turn < 6; turn++) {
      const invoke = await bedrockClient.send(
        new InvokeModelCommand({
          modelId,
          body: JSON.stringify({
            anthropic_version: "bedrock-2023-05-31",
            max_tokens: 1500,
            tools,
            messages: conversation,
          }),
        })
      );

      const responsePayload = JSON.parse(
        new TextDecoder().decode(invoke.body)
      );
      const toolCall = (responsePayload.content ?? []).find(
        (item: any) => item.type === "tool_use"
      ) as ToolCall | undefined;

      if (toolCall) {
        let toolResult: Record<string, unknown>;

        try {
          if (toolCall.name === "retrieve_knowledge") {
            const query =
              (toolCall.input?.query as string | undefined) ?? message;
            const { context, sources } = await callKnowledgeBase(query);
            knowledgeSources = sources;
            toolResult = { context, sources };
          } else if (toolCall.name === "call_rest_api") {
            const result = await callRestApi(toolCall.input ?? {});
            apiCalls.push(result);
            toolResult = result;
          } else {
            toolResult = {
              error: `Unsupported tool request: ${toolCall.name}`,
            };
          }
        } catch (toolError: any) {
          toolResult = {
            error: toolError?.message ?? "Tool execution failed.",
          };
        }

        conversation.push({
          role: "assistant",
          content: [toolCall],
        });

        conversation.push({
          role: "user",
          content: [
            {
              type: "tool_result",
              tool_use_id: toolCall.id,
              content: [
                {
                  type: "text",
                  text: JSON.stringify(toolResult),
                },
              ],
            },
          ],
        });

        continue;
      }

      const answer =
        (responsePayload.content ?? [])
          .filter((item: any) => item.type === "text")
          .map((item: any) => item.text)
          .filter(Boolean)
          .join("\n")
          .trim() || "I could not generate a response.";

      return {
        statusCode: 200,
        headers: { "Access-Control-Allow-Origin": "*" },
        body: JSON.stringify({
          response: answer,
          sources: knowledgeSources,
          apiCalls,
        }),
      };
    }

    return {
      statusCode: 500,
      headers: { "Access-Control-Allow-Origin": "*" },
      body: JSON.stringify({ error: "Exceeded maximum tool turns." }),
    };
  } catch (error: any) {
    console.error("Handler error", error);
    return {
      statusCode: 500,
      headers: { "Access-Control-Allow-Origin": "*" },
      body: JSON.stringify({
        error: error?.message ?? "Failed to process the request.",
      }),
    };
  }
};

export default handler;

import { FormEvent, useState } from "react";

type ChatMessage = {
  role: "user" | "assistant";
  text: string;
  sources?: any[];
  apiCalls?: any[];
};

const API_URL =
  import.meta.env.VITE_API_URL ||
  "https://your-api-id.execute-api.ap-southeast-2.amazonaws.com";

function App() {
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [input, setInput] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!input.trim() || loading) return;

    setError(null);
    const userMessage: ChatMessage = { role: "user", text: input.trim() };
    setMessages((prev) => [...prev, userMessage]);
    setInput("");
    setLoading(true);

    try {
      const response = await fetch(API_URL, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ message: userMessage.text }),
      });

      if (!response.ok) {
        throw new Error(
          `API request failed with status ${response.status}: ${await response.text()}`
        );
      }

      const data = await response.json();
      const assistantMessage: ChatMessage = {
        role: "assistant",
        text: data.response ?? "No answer returned.",
        sources: data.sources ?? [],
        apiCalls: data.apiCalls ?? [],
      };

      setMessages((prev) => [...prev, assistantMessage]);
    } catch (err: any) {
      const message =
        err?.message ?? "Unexpected error occurred while calling the API.";
      setError(message);
      setMessages((prev) => [
        ...prev,
        {
          role: "assistant",
          text: "I ran into a problem reaching the backend.",
        },
      ]);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div
      style={{
        maxWidth: 960,
        margin: "0 auto",
        padding: "24px 16px 48px",
        fontFamily: "system-ui, -apple-system, BlinkMacSystemFont, sans-serif",
      }}
    >
      <header style={{ marginBottom: 24 }}>
        <h1 style={{ margin: 0 }}>AWS Knowledge-Base Chatbot</h1>
        <p style={{ color: "#555", marginTop: 8 }}>
          The assistant can read your Bedrock knowledge base and call a sample
          public API (JSONPlaceholder) when needed.
        </p>
      </header>

      <main>
        <section
          style={{
            border: "1px solid #e0e0e0",
            borderRadius: 12,
            padding: 20,
            minHeight: 360,
            background: "#fafafa",
            marginBottom: 20,
            overflowY: "auto",
          }}
        >
          {messages.length === 0 && (
            <div style={{ color: "#777" }}>
              Try asking something like “Help me check the customer record for
              user 1.”
            </div>
          )}

          {messages.map((message, index) => (
            <div key={index} style={{ marginBottom: 18 }}>
              <div
                style={{
                  fontWeight: 600,
                  marginBottom: 6,
                  color: message.role === "user" ? "#0d47a1" : "#00695c",
                }}
              >
                {message.role === "user" ? "You" : "Assistant"}
              </div>
              <div>{message.text}</div>

              {message.sources && message.sources.length > 0 && (
                <details style={{ marginTop: 10 }}>
                  <summary>Knowledge base excerpts</summary>
                  <ul style={{ paddingLeft: 20, marginTop: 8 }}>
                    {message.sources.map((source, idx) => (
                      <li key={idx} style={{ marginBottom: 6 }}>
                        {(source.content ?? [])
                          .map((chunk: any) => chunk.text)
                          .filter(Boolean)
                          .join(" ")
                          .slice(0, 180) || "No preview available."}
                      </li>
                    ))}
                  </ul>
                </details>
              )}

              {message.apiCalls && message.apiCalls.length > 0 && (
                <details style={{ marginTop: 10 }}>
                  <summary>API calls</summary>
                  <ul style={{ paddingLeft: 20, marginTop: 8 }}>
                    {message.apiCalls.map((apiCall, idx) => (
                      <li key={idx} style={{ marginBottom: 8 }}>
                        <div>
                          <strong>
                            {apiCall.method} {apiCall.path}
                          </strong>{" "}
                          — status {apiCall.status}{" "}
                          {apiCall.ok ? "(success)" : "(error)"}
                        </div>
                        <pre
                          style={{
                            background: "#1e1e1e",
                            color: "#dcdcdc",
                            padding: 12,
                            borderRadius: 8,
                            overflowX: "auto",
                            fontSize: 12,
                          }}
                        >
                          {JSON.stringify(apiCall.data ?? null, null, 2)}
                        </pre>
                      </li>
                    ))}
                  </ul>
                </details>
              )}
            </div>
          ))}
        </section>

        <form onSubmit={handleSubmit} style={{ display: "flex", gap: 12 }}>
          <input
            value={input}
            onChange={(event) => setInput(event.target.value)}
            placeholder="Ask the assistant anything…"
            disabled={loading}
            style={{
              flex: 1,
              padding: "12px 14px",
              fontSize: 16,
              borderRadius: 10,
              border: "1px solid #c4c4c4",
            }}
          />
          <button
            type="submit"
            disabled={loading}
            style={{
              background: "#0d47a1",
              color: "#fff",
              border: "none",
              borderRadius: 10,
              padding: "12px 20px",
              fontSize: 16,
              cursor: loading ? "not-allowed" : "pointer",
              opacity: loading ? 0.6 : 1,
            }}
          >
            {loading ? "Sending…" : "Send"}
          </button>
        </form>

        {error && (
          <div
            style={{
              marginTop: 12,
              padding: "10px 14px",
              background: "#ffebee",
              color: "#b71c1c",
              borderRadius: 10,
            }}
          >
            {error}
          </div>
        )}
      </main>
    </div>
  );
}

export default App;

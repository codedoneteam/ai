// Подключается через --extension только для сеанса ./run.sh --pi с Honcho.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  const url = process.env.AIU_HONCHO_MCP_URL;
  if (!url || !process.env.HONCHO_API_KEY) throw new Error("Нет параметров подключения Honcho");
  if (!pi.registerMcpServer) throw new Error("Для Honcho пересоберите образ PI с поддержкой MCP");

  pi.registerMcpServer("honcho", {
    url,
    headers: {
      Authorization: "Bearer ${HONCHO_API_KEY}",
      "X-Honcho-Workspace-ID": "aiu7",
    },
    timeout: 600,
    description: "Local persistent memory shared with Codex. Search previous notes or save requested information.",
    // Не тратим контекст на все схемы MCP при каждом запросе.
    exposure: "deferred",
    toolExposure: { search: "direct", create_session: "direct", add_messages_to_session: "direct" },
  });
}

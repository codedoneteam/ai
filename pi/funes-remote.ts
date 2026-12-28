// Подключение Funes на VM только на время сеанса pix.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  const { PIX_PROJECT, PIX_VM, PIX_ZONE } = process.env;
  if (!PIX_PROJECT || !PIX_VM || !PIX_ZONE) throw new Error("Не заданы параметры VM для Funes");
  if (!pi.registerMcpServer) throw new Error("Для Funes нужна версия Pi с поддержкой MCP");
  pi.registerMcpServer("funes_vm", {
    command: "gcloud",
    args: ["compute", "ssh", PIX_VM, `--project=${PIX_PROJECT}`, `--zone=${PIX_ZONE}`, "--quiet",
      "--command=docker exec -i aiu7_codex funes mcp"],
    timeout: 60,
    exposure: "deferred",
    description: "Постоянная память Funes на сервере. Используй её для поиска ранее проиндексированной информации.",
  });
}

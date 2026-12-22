import { Server } from '@modelcontextprotocol/server';
import { getConfig, VERSION, type RuntimeConfig } from '../config/env.ts';
import { HttpClient } from '../core/http-client.ts';
import type { Resolver } from '../core/url-policy.ts';
import {
  fetchReadableInputSchema,
  fetchReadableToolDefinition,
  handleFetchReadable,
} from './tools/fetch-readable.tool.ts';
import {
  handleResolveOpenAccess,
  resolveOpenAccessInputSchema,
  resolveOpenAccessToolDefinition,
} from './tools/resolve-open-access.tool.ts';

export const TOOL_DEFINITIONS = Object.freeze([
  fetchReadableToolDefinition,
  resolveOpenAccessToolDefinition,
]);

export interface ServerDependencies {
  config?: RuntimeConfig;
  resolver?: Resolver;
}

export function createMcpServer(dependencies: ServerDependencies = {}): Server {
  const config = dependencies.config ?? getConfig();
  const http = new HttpClient(config, dependencies.resolver);
  const server = new Server(
    { name: 'research-mcp', version: VERSION },
    { capabilities: { tools: {} } },
  );

  server.setRequestHandler('tools/list', async () => ({ tools: [...TOOL_DEFINITIONS] }));
  server.setRequestHandler('tools/call', async (request) => {
    const args = request.params.arguments ?? {};
    try {
      switch (request.params.name) {
        case 'fetch_readable':
          return jsonContent(await handleFetchReadable(fetchReadableInputSchema.parse(args), http));
        case 'resolve_open_access':
          return jsonContent(
            await handleResolveOpenAccess(resolveOpenAccessInputSchema.parse(args), http, config),
          );
        default:
          return jsonContent({ ok: false, error: `Unknown tool: ${request.params.name}` }, true);
      }
    } catch (error) {
      return jsonContent(
        { ok: false, error: error instanceof Error ? error.message : 'Tool execution failed' },
        true,
      );
    }
  });
  return server;
}

function jsonContent(payload: unknown, isError = false) {
  return {
    content: [{ type: 'text' as const, text: JSON.stringify(payload, null, 2) }],
    isError,
  };
}

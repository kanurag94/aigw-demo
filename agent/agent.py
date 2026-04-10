# Envoy AI Gateway MCP Agent Demo
#
# An AI agent that connects to the MCP gateway and uses tools from
# multiple MCP servers aggregated behind the gateway.
#
# Usage:
#   uv run --exact -q --env-file .env agent.py "List open issues in envoyproxy/ai-gateway"
#
# /// script
# dependencies = [
#     "openai-agents",
#     "httpx",
#     "mcp",
# ]
# ///

import argparse
import asyncio
import os
import sys

from agents import Agent, OpenAIProvider, RunConfig, Runner
from agents.mcp import MCPServerStreamableHttp


async def main(prompt: str, model_name: str, mcp_url: str):
    async with MCPServerStreamableHttp(
        name="Envoy AI Gateway MCP",
        params={"url": mcp_url, "timeout": 30.0},
        cache_tools_list=True,
        client_session_timeout_seconds=30.0,
    ) as server:
        model = OpenAIProvider(use_responses=False).get_model(model_name)
        agent = Agent(name="Assistant", model=model, mcp_servers=[server])
        result = await Runner.run(
            starting_agent=agent,
            input=prompt,
            run_config=RunConfig(workflow_name="Envoy AI Gateway Demo"),
        )
        print(result.final_output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="MCP Agent via Envoy AI Gateway")
    parser.add_argument(
        "prompt",
        help="Prompt to evaluate",
        default=sys.stdin,
        type=argparse.FileType("r"),
        nargs="?",
    )
    parser.add_argument(
        "--model",
        help="Model name",
        default=os.getenv("CHAT_MODEL", "gpt-4o-mini"),
    )
    parser.add_argument(
        "--mcp-url",
        help="MCP gateway URL",
        default=os.getenv("MCP_URL", "http://localhost:8080/mcp"),
    )
    args = parser.parse_args()
    prompt = args.prompt.read() if hasattr(args.prompt, "read") else args.prompt

    print(f"Model:   {args.model}")
    print(f"MCP URL: {args.mcp_url}")
    print(f"Prompt:  {prompt}")
    print("---")

    asyncio.run(main(prompt, args.model, args.mcp_url))

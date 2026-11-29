#!/bin/sh
# headersHelper for the vikunja MCP server: the token stays in Herdr's file, never in Claude's config.
token=$(tr -d '[:space:]' < "$HOME/.config/herdr-app/.vikunja-token") || exit 1
printf '{"Authorization":"Bearer %s"}\n' "$token"

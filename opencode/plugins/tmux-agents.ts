// Reports opencode's state to tmux through bin/tmux-agent-state, so the tmux
// bar tally and the session switcher (prefix s) see it next to Claude and Codex.
// Linked into ~/.config/opencode/plugins/ by link_up. opencode 2.x plugin format.
//
// Plugins run in opencode's server (usually the shared `opencode serve
// --service`), once per project directory, and every instance sees every
// session's events. So each instance handles only its own directory's
// sessions, and the script finds the tmux pane from the session's directory
// and id rather than from $TMUX_PANE, which belongs to whoever started the server.
import { spawn } from "node:child_process"
import { homedir } from "node:os"

const script = `${homedir()}/.local/bin/tmux-agent-state`

type Info = { root: string; dir?: string; child: boolean }

export default {
  id: "tmux-agent-state",
  async setup(ctx: any) {
    const here: string | undefined = ctx.location?.directory
    const sessions = new Map<string, Promise<Info>>()
    const toolNames = new Map<string, string>()
    const questions = new Set<string>()

    // Root session (subagents run in child sessions) and directory, cached.
    const info = (id: string): Promise<Info> => {
      let p = sessions.get(id)
      if (!p) {
        p = (async () => {
          try {
            const s = await ctx.session.get({ sessionID: id })
            const dir = s?.location?.directory
            if (s?.parentID) return { ...(await info(s.parentID)), child: true }
            return { root: id, dir, child: false }
          } catch {
            return { root: id, dir: here, child: false }
          }
        })()
        sessions.set(id, p)
      }
      return p
    }

    const report = (s: Info, state: string, tool = "", arg = "") => {
      const hook = { cwd: s.dir ?? here, session_id: s.root, tool_name: tool, tool_input: { command: arg } }
      try {
        const p = spawn(script, ["opencode", state], { stdio: ["pipe", "ignore", "ignore"] })
        p.on("error", () => {})
        p.stdin?.on("error", () => {})
        p.stdin?.end(JSON.stringify(hook))
      } catch {}
    }

    const handle = async (type: string, d: any) => {
      if (!d?.sessionID) return
      const s = await info(d.sessionID)
      if (here && s.dir && s.dir !== here) return
      switch (type) {
        case "session.execution.started":
          report(s, "working")
          break
        case "session.tool.input.started":
          if (d.id && d.name) toolNames.set(d.id, d.name)
          // The question tool waits on you until it is answered.
          if (d.name === "question") {
            questions.add(d.id)
            report(s, "waiting", "question")
          }
          break
        case "session.tool.called": {
          const name = toolNames.get(d.id) ?? "tool"
          if (name === "question") break
          report(s, "working", name, String(d.input?.command ?? d.input?.filePath ?? d.input?.path ?? ""))
          break
        }
        case "session.tool.success":
        case "session.tool.failed":
          toolNames.delete(d.id)
          if (questions.delete(d.id)) report(s, "working")
          break
        case "permission.asked":
          report(s, "waiting", d.action ?? "permission", (d.resources ?? []).join(" "))
          break
        case "permission.replied":
          report(s, "working")
          break
        case "session.execution.succeeded":
        case "session.execution.failed":
        case "session.execution.interrupted":
          if (!s.child) report(s, "done")
          break
      }
    }

    ;(async () => {
      try {
        for await (const e of ctx.event.subscribe({}) as AsyncIterable<any>) {
          handle(e.type, e.data ?? e.properties).catch(() => {})
        }
      } catch {}
    })()
  },
}

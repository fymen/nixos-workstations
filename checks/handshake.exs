# Smoke test only. All protocol handling belongs to the official release.
alias SymphonyElixir.{Config, Workflow, Workspace, PromptBuilder, Tracker, Codex.AppServer}
alias SymphonyElixir.Tracker.Issue

Logger.configure(level: :warning)
:ok = Workflow.set_workflow_file_path("/WORKFLOW.md")
:ok = Config.validate!()
settings = Config.settings!()
"github" = settings.tracker.kind
["symphony:ready"] = settings.tracker.required_labels
%{"repo" => "fymen/nixos-workstations", "token" => "$GITHUB_TOKEN"} = settings.tracker.provider
[%{"name" => "github_api"}] = Tracker.bind_agent_tools().tool_specs
1 = settings.agent.max_concurrent_agents
1 = settings.agent.max_turns
900_000 = settings.codex.turn_timeout_ms

# Exercise upstream's own cache against a replaced runtime file. No API calls.
alias SymphonyElixir.WorkflowStore
runtime = "/tmp/current.md"
File.cp!("/WORKFLOW.md", runtime)
:ok = Workflow.set_workflow_file_path(runtime)
{:ok, _} = WorkflowStore.start_link()
first = Tracker.bind_agent_tools()
File.write!(runtime <> ".new", String.replace(File.read!(runtime), "$GITHUB_TOKEN", ~s("offline-rotated")))
File.rename!(runtime <> ".new", runtime)
%{"token" => "offline-rotated"} = Tracker.bind_agent_tools().tracker_settings.provider
%{"token" => "$GITHUB_TOKEN"} = first.tracker_settings.provider
:ok = Workflow.set_workflow_file_path("/WORKFLOW.md")
:ok = WorkflowStore.force_reload()
IO.puts("Official WorkflowStore reloaded a new read grant and kept the prior binding")
"codex app-server" = settings.codex.command
issue = %Issue{id: "91", identifier: "GH-91", dispatchable: true, labels: ["symphony:ready"]}
true = Issue.routable?(issue, settings.tracker.required_labels)
false = Issue.routable?(%{issue | labels: []}, settings.tracker.required_labels)
false = Issue.routable?(%{issue | dispatchable: false}, settings.tracker.required_labels)
prompt = PromptBuilder.build_prompt(issue)
true = String.contains?(prompt, "GH-91")
true = String.valid?(prompt)
{:ok, _} = Jason.encode(prompt)

{:ok, workspace} = Workspace.create_for_issue(issue)
true = File.regular?(Path.join(workspace, "AGENTS.md"))
{:ok, session} = AppServer.start_session(workspace)
try do
  true = is_binary(session.thread_id) and session.thread_id != ""
  "on-request" = session.approval_policy
  false = session.auto_approve_requests
  "workspace-write" = session.thread_sandbox
  %{"networkAccess" => false, "writableRoots" => [^workspace]} = session.turn_sandbox_policy
  IO.puts("Official Symphony → Codex App Server thread opened, zero turns")
after
  AppServer.stop_session(session)
end

# Exercise the real hooks both on exit and when Symphony cleans a closed Issue.
for event <- ["exit", "cleanup"] do
  {:ok, dir} = Workspace.create_for_issue(issue)
  {_, 0} = System.cmd("git", ["init", "-q", "-b", "codex/gh-91"], cd: dir)
  File.write!(Path.join(dir, ".git/symphony-event"), event <> "\n")
  File.write!(Path.join(dir, "new.org"), "unsent")
  saved = Path.join([System.fetch_env!("STATE_DIRECTORY"), "handoff", issue.identifier, event])
  File.mkdir_p!(saved)
  if event == "exit", do: Workspace.run_after_run_hook(dir, issue), else: Workspace.remove_issue_workspaces(issue)
  false = File.exists?(dir)
  "unsent" = File.read!(Path.join(saved, "tree/new.org"))
end
IO.puts("Official after_run and before_remove preserved both workspaces")

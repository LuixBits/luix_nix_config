# PC-only Hermes profile backed by the existing local Qwen 4 weights and runtime.
# No boot service, gateway, new model download, or modification to the Strata setup.
{ inputs, lib, pkgs, primaryUser, ... }:
let
  hermes = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.hermes-agent;
  model = "qwen4-local";
  port = 43925;
  base = "http://127.0.0.1:${toString port}";
  service = "hermes-qwen4.service";
  modelCache = "Mass/Youtube/LuixBits/qwen4-selfhosting/cache";
  hermesConfig = pkgs.writeText "hermes-codex-qwen-config.yaml" (builtins.toJSON {
    model = {
      provider = "openai-codex";
      default = "gpt-6.2-sol";
      openai_runtime = "auto"; # Hermes loop; codex_app_server does not support delegate_task.
    };
    agent.reasoning_effort = "medium";
    auth.adopt_external_logins = false; # Use a separate Hermes OAuth login; don't touch Codex's login state.
    fallback_providers = [ ];
    delegation = {
      backend = "default";
      inherit model;
      base_url = "${base}/v1";
      api_mode = "chat_completions";
      api_key = "local-only"; # Dummy token; the worker endpoint binds only to loopback.
      fallback_providers = [ ];
      request_overrides.tool_choice = "none"; # Worker is for analysis, not tool execution.
      max_concurrent_children = 1;
      max_spawn_depth = 1;
      orchestrator_enabled = false;
      oneshot_max_children = 1;
      inherit_mcp_toolsets = false;
      subagent_auto_approve = false;
      max_iterations = 4;
      max_summary_chars = 3200;
      child_timeout_seconds = 150;
      reasoning_effort = "none";
    };
    auxiliary.background_review.enabled = false;
    auxiliary.title_generation = {
      inherit model;
      provider = "custom";
      base_url = "${base}/v1";
      api_key = "local-only";
    };
  });
  rules = pkgs.writeText "hermes-codex-qwen-SOUL.md" ''
    # Working agreement: Codex lead, local Qwen worker

    Use the Codex lead to decide scope, plan architecture, make nontrivial edits,
    debug ambiguous failures, and verify and integrate results. Keep credentials,
    production operations, security, migrations, publishing, and final judgment
    with the lead and the user's approval where needed.

    Delegate independent, checkable text work to one local Qwen worker at a time:
    summarize a test or build log excerpt, cluster already-collected findings,
    extract a checklist or table from supplied notes, or draft test cases from a
    stable spec. Delegate only when the saving outweighs another model round trip.
    For small deterministic transforms, use a script instead. For uncertain
    technical claims, verify primary evidence rather than trusting a summary.

    Give the worker only the relevant excerpts (aim below 12k tokens), one goal,
    exact expected output and one acceptance check. Do not send conversation
    history, attachments or extra workspace material.
    The task must be answerable from the text provided: never instruct it to
    read files, run commands, use a browser or MCP, edit, or contact anyone.
    Do not hand it secrets, private messages, account data or whole repositories.
    Ask for a short answer, evidence pointers and uncertainties. Distinguish
    observed errors, hypotheses and missing evidence.

    Check the answer against the source, or a parser/tests when applicable.
    Reject malformed or unsupported answers. On local failure, don't spawn a
    hosted replacement: report the local failure and ask before taking over a
    task that was meant to be offloaded. Do not create more jobs automatically.
  '';
in
{
  home-manager.users.${primaryUser} = { config, ... }:
    let
      home = config.home.homeDirectory;
      profile = ".local/share/hermes-codex-qwen";
      runtime = "${home}/${modelCache}/llama-b12973-vulkan/llama-b12973";
      weights = "${home}/${modelCache}/models/UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS";
      # Invoke Nix's loader explicitly, rather than depending on the cached
      # binary's embedded store interpreter surviving garbage collection.
      libPath = lib.makeLibraryPath [
        pkgs.stdenv.cc.cc.lib
        pkgs.openssl
        pkgs.vulkan-loader
      ];
      qwen = pkgs.writeShellScript "hermes-qwen4-server" ''
        set -eu
        for f in ${lib.escapeShellArgs [
          "${runtime}/llama-server"
          "${runtime}/libggml-vulkan.so"
          "${weights}-00001-of-00002.gguf"
          "${weights}-00002-of-00002.gguf"
        ]}; do
          if [ ! -r "$f" ]; then
            printf 'Qwen 4 runtime or weight shard missing: %s\n' "$f" >&2
            exit 1
          fi
        done

        # Card IDs can change. Check the verified RX 7900 XTX by PCI address.
        gpu=/sys/bus/pci/devices/0000:03:00.0
        if [ "$(cat "$gpu/vendor")" != 0x1002 ] || [ "$(cat "$gpu/device")" != 0x744c ]; then
          echo "Expected desktop Radeon not found; not running Qwen on another GPU." >&2
          exit 1
        fi
        total=$(cat "$gpu/mem_info_vram_total")
        used=$(cat "$gpu/mem_info_vram_used")
        if [ "$((total - used))" -lt "$((19 * 1024 * 1024 * 1024))" ]; then
          echo "Qwen needs 19 GiB of free Radeon VRAM at startup; close the competing GPU workload and retry." >&2
          exit 1
        fi

        # A 129K-token request peaked at 18 GiB above the desktop baseline with a 1024-token microbatch.
        # ggml looks in the working directory for dynamic backends when invoked through ld.so.
        cd "${runtime}"
        export LD_LIBRARY_PATH=${lib.escapeShellArg "${runtime}:${libPath}:/run/opengl-driver/lib"}
        exec ${pkgs.stdenv.cc.bintools.dynamicLinker} ${lib.escapeShellArg "${runtime}/llama-server"} \
          -m ${lib.escapeShellArg "${weights}-00001-of-00002.gguf"} \
          --alias ${model} --host 127.0.0.1 --port ${toString port} \
          --device Vulkan0 -ngl 99 -ot per_layer_token_embd=CPU \
          --load-mode mmap --lazy-mode on --fit off -c 131072 -np 1 \
          -b 2048 -ub 1024 -t 8 -tb 16 -ctk q8_0 -ctv q8_0 -fa on \
          --jinja --reasoning off --cache-ram 0 --sleep-idle-seconds 300
      '';
      launcher = pkgs.writeShellApplication {
        name = "hermes-qwen";
        runtimeInputs = [ pkgs.curl pkgs.jq pkgs.systemd ];
        text = ''
          umask 077
          export HERMES_HOME=${lib.escapeShellArg "${home}/${profile}"}
          case "''${1:-chat}" in
            chat|qwen-check) ;;
            *) exec ${lib.getExe hermes} "$@" ;;
          esac
          systemctl --user start ${service}
          for ((i=0; i<120; i++)); do
            if curl -fsS --max-time 2 ${base}/health >/dev/null 2>&1; then
              if ! curl -fsS --max-time 3 ${base}/v1/models \
                  | jq -e --arg model ${model} 'any(.data[]; .id == $model)' >/dev/null; then
                echo "Unexpected model at the Qwen endpoint; not starting Hermes." >&2
                exit 1
              fi
              if [ "''${1:-}" = qwen-check ]; then
                echo "Local Qwen 4 API is ready. No Codex call was made."
                exit 0
              fi
              exec ${lib.getExe hermes} "$@"
            fi
            if ! systemctl --user is-active --quiet ${service}; then
              echo "Qwen service failed. Check: journalctl --user -u ${service} -n 40" >&2
              exit 1
            fi
            sleep 1
          done
          echo "Qwen API did not become ready. No Codex call was made." >&2
          exit 1
        '';
      };
    in
    {
      home.packages = [ hermes launcher ];
      home.file."${profile}/config.yaml".source = hermesConfig;
      home.file."${profile}/SOUL.md".source = rules;

      systemd.user.services.hermes-qwen4 = {
        Unit.Description = "On-demand local Qwen 4 worker for Hermes";
        Service = {
          Type = "exec";
          ExecStart = qwen;
          TimeoutStopSec = 25;
          MemoryMax = "24G";
          MemorySwapMax = 0;
          NoNewPrivileges = true;
          UMask = "0077";
        };
        # No Install/WantedBy: the launcher starts it only when requested.
      };
    };
}

# If not running interactively, don't do anything
case $- in
    *i*) ;;
      *) return;;
esac

# Path
[ -d "$HOME/bin" ] && PATH="$HOME/bin:$PATH"
[ -d "$HOME/.local/bin" ] && PATH="$HOME/.local/bin:$PATH"
[ -d "$HOME/.volta" ] && VOLTA_HOME="$HOME/.volta" && PATH="$VOLTA_HOME/bin:$PATH"
[ -d "$HOME/.opencode/bin" ] && PATH="$HOME/.opencode/bin:$PATH"

# alacritty exports COLORTERM in [env], but ssh doesn't forward it. Setting
# it here makes tmux pass nvim/opencode truecolor through over ssh instead
# of downgrading to a 256-color approximation that doesn't match the bg.
export COLORTERM=truecolor

# Editor
editor='vim'
if command -v nvim >/dev/null 2>&1; then
    editor='nvim'
    alias vim='nvim'
fi
export EDITOR=$editor

# History
export HISTSIZE=1000
export HISTCONTROL=erasedups

# Silence the readline bell (ambiguous tab completion, etc). Every BEL makes
# alacritty ask macOS for attention, which bounces the dock icon.
bind 'set bell-style none' 2>/dev/null

# fzf
[ -f "$HOME/.fzf.bash" ] && source $HOME/.fzf.bash
export FZF_DEFAULT_COMMAND='rg --files'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_DEFAULT_OPTS='--tmux'

# gpg-agent for SVN
GPG_TTY=$(tty)
export GPG_TTY

# opencode wraps OSC 52 in a tmux DCS passthrough when $TMUX is set, which
# forwards clipboard to the outer terminal instead of the tmux paste buffer.
# Unsetting TMUX/STY makes it emit bare OSC 52 that tmux captures directly
# (requires set-clipboard on in tmux.conf).
alias opencode='env -u TMUX -u STY opencode'
alias oc='env -u TMUX -u STY opencode'

# opencode "yolo": auto-approve permission prompts. In v1 the TUI had no
# flag for this, so we injected permissions via OPENCODE_PERMISSION; v2
# dropped that env var and added a native --auto flag instead.
ocd() {
    env -u TMUX -u STY \
        opencode --auto "$@"
}

# Aider
alias aid='aider --no-gitignore --subtree-only --chat-language english'

function aid-subdir() {
    directory=$(dirname $1)
    filename=$(basename $1)
    depth=${2:-0}
    cd $directory

    while [ $depth -gt 0 ]; do
      cd ..
      depth=$((depth - 1))
    done

    aid $1
}

# Push a file from this remote back to the macOS host's ~/Downloads via the
# RemoteForward 6788:localhost:22 declared in the host's ~/.ssh/config (see
# bashrc_osx for the one-time setup). No-ops silently if the forward isn't
# up (e.g. you SSH'd in from somewhere that's not the Mac).
function remotesend() {
    scp -P 6788 $1 localhost:~/Downloads
}

# FOS env
export USESUDO=$(which sudo)
[ -f "$HOME/fos_node_env" ] && source $HOME/fos_node_env

# FOS aliases
alias fgtdev-admin='fos-dev conf get fortigate_user | awk -F ": " "{print \$2}"'
alias fgtdev-fgt='fos-dev conf get fortigate | awk -F ": " "{print \$2}"'
alias fgtdev-port='fos-dev conf get ssh_port | awk -F ": " "{print \$2}"'
alias sshfgt='ssh -p $(fgtdev-port) $(fgtdev-admin)@$(fgtdev-fgt)'

# Development aliases
alias c='claude'
alias clauded="claude --dangerously-skip-permissions"
alias create-fos-tags='git ls-files | grep -E "*\.(c|cpp|h)$" |
grep -v -E "^linux-|^tools|^cooked|^tests" |
ctags -R -L -'
alias gerrit-review-push='git push origin HEAD:refs/for/$(git rev-parse --abbrev-ref HEAD)'

# API keys
[ -f "$HOME/.api-keys.bash" ] && source $HOME/.api-keys.bash

# Print 256 color map for reference
function printcolors() {
    n=${1-16}
    for i in {0..255}; do
        printf "\e[48;05;%sm  %-3s  " $i $i
        if [[ $((($i + 1) % $n)) == 0 ]]; then
            printf "\n"
        fi
    done
    echo -e "\e[m"
}

# Development tmux helper
function devsession() {
    directory=${1%/}
    (cd $directory && tmux new -s $directory)
}

# Git worktree + tmux session helper
function worksession() {
    if [ $# -lt 3 ]; then
        echo "Usage: worksession <repo-dir> <branch-name> <base-branch>"
        return 1
    fi

    directory=${1%/}
    branch=$2
    base=$3
    # repo/branch: the tmux bar shows these as ›branch next to their repo
    session_name="${directory}/${branch}"
    repo_name="$(basename "$directory")"
    repo_parent="$(dirname "$directory")"
    worktree_path="${repo_parent}/${repo_name}-${branch}"

    if [ ! -d "$directory/.git" ]; then
        echo "Error: '$directory' is not a git repository"
        return 1
    fi

    if (cd "$directory" && git show-ref --verify --quiet "refs/heads/$branch"); then
        echo "Error: branch '$branch' already exists"
        return 1
    fi

    if [ -d "$worktree_path" ]; then
        echo "Error: worktree directory '$worktree_path' already exists"
        return 1
    fi

    (cd "$directory" && git fetch origin)

    if (cd "$directory" && git show-ref --verify --quiet "refs/remotes/origin/$branch"); then
        echo "Remote branch 'origin/$branch' found, creating worktree from remote..."
        if ! (cd "$directory" && git worktree add "../${repo_name}-${branch}" -b "$branch" "origin/$branch"); then
            echo "Error: failed to create worktree from remote branch"
            return 1
        fi
    else
        if ! (cd "$directory" && git worktree add --no-track "../${repo_name}-${branch}" -b "$branch" "$base"); then
            echo "Error: failed to create worktree"
            return 1
        fi
    fi

    (cd "$worktree_path" && tmux new -s "$session_name")
}

# Prints how the content of ref $2 reached $3 in repo $1, or fails:
# ancestor (merge/ff), every commit cherry-picked (rebase-merge, Gerrit),
# or the collapsed branch diff matches one commit (squash). Patch-ids
# include context lines, so a rebase over nearby edits reads as not landed.
function _worksweep_landed() {
    local repo=$1 ref=$2 target=$3 base sq
    base=$(git -C "$repo" merge-base "$target" "$ref") || return 1
    git -C "$repo" merge-base --is-ancestor "$ref" "$target" && { echo ancestor; return 0; }
    # git cherry patch-ids every target commit since base; bound it on huge repos
    [ "$(git -C "$repo" rev-list --count "$base..$target")" -le "${WORKSWEEP_MAX_BEHIND:-5000}" ] || return 1
    git -C "$repo" cherry "$target" "$ref" | grep -q '^+' || { echo cherry-picked; return 0; }
    sq=$(git -C "$repo" commit-tree "$ref^{tree}" -p "$base" -m _) || return 1
    [[ $(git -C "$repo" cherry "$target" "$sq") == -* ]] && echo squashed
}

# Prints the merged GitLab MR whose head, or one of whose commits, is $3
# (branch $2, project API base $1). Opt-in: needs GITLAB_TOKEN, jq, and the
# API base worksweep builds from WORKSWEEP_GITLAB_URL. Catches what the git
# checks cannot: merges after a history rewrite, or a diverged final squash.
function _worksweep_mr_merged() {
    local api=$1 br=$2 tip=$3 mrs iid sha
    [ -n "$api" ] || return 1
    mrs=$(curl -sf --max-time 10 -H "PRIVATE-TOKEN: $GITLAB_TOKEN" \
        "$api/merge_requests?state=merged&per_page=20&source_branch=$(jq -rn --arg b "$br" '$b|@uri')" |
        jq -r '.[] | "\(.iid) \(.sha)"') || return 1
    while read -r iid sha; do
        [ -n "$iid" ] || continue
        if [ "$sha" = "$tip" ] ||
            curl -sf --max-time 10 -H "PRIVATE-TOKEN: $GITLAB_TOKEN" \
                "$api/merge_requests/$iid/commits?per_page=100" | jq -r '.[].id' | grep -qx "$tip"; then
            echo "MR !$iid"
            return 0
        fi
    done <<<"$mrs"
    return 1
}

# Remove worktrees whose branch landed on the default branch, plus their
# local branch. Dry run unless --apply. A worktree with a worksession tmux
# session or a process running inside it is reported busy and left alone.
# Never removes a worktree with changes, except edits to files named in
# WORKSWEEP_NOISE (default package-lock.json, rewritten by any npm install).
# Gitignored keep dirs (WORKSWEEP_KEEP_DIRS, default "scratch") that removal
# would wipe are moved to WORKSWEEP_ARCHIVE (~/.local/share/worksweep) first;
# set WORKSWEEP_KEEP_DIRS= (empty) to let them go with the worktree.
# Set GITLAB_TOKEN and WORKSWEEP_GITLAB_URL (https://gitlab.example.com) to
# also accept a merged MR as proof.
function worksweep() {
    if [ $# -lt 1 ]; then
        echo "Usage: worksweep <repo-dir> [--apply]"
        return 1
    fi

    local repo=${1%/} apply=$2 target api= proj archive cwds
    if [ ! -d "$repo/.git" ]; then
        echo "Error: '$repo' is not a git repository"
        return 1
    fi

    git -C "$repo" fetch -q --prune origin || return 1
    target=$(git -C "$repo" symbolic-ref -q --short refs/remotes/origin/HEAD || echo origin/main)
    archive="${WORKSWEEP_ARCHIVE:-$HOME/.local/share/worksweep}/$(basename "$(cd "$repo" && pwd)")"
    if [ -n "$GITLAB_TOKEN" ] && [ -n "$WORKSWEEP_GITLAB_URL" ] && command -v jq >/dev/null; then
        # git@host:group/proj.git, ssh://git@host:port/group/proj.git, https://host/group/proj.git
        proj=$(git -C "$repo" remote get-url origin | sed -E 's#\.git$##; s#^[a-z+]+://[^/]+/##; s#^[^@/]+@[^:]+:##')
        api="${WORKSWEEP_GITLAB_URL%/}/api/v4/projects/$(jq -rn --arg p "$proj" '$p|@uri')"
    fi

    cwds=$(lsof -a -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')

    # First porcelain block is the main worktree; detached worktrees have no branch line
    git -C "$repo" worktree list --porcelain |
        awk '/^worktree/{w=substr($0,10); n++} /^branch/ && n>1 {sub("refs/heads/","",$2); print $2 "\t" w}' |
        while IFS=$'\t' read -r br wt; do
            local up how kept= dest d
            up=$(git -C "$repo" rev-parse -q --verify --abbrev-ref "$br@{u}" 2>/dev/null)
            [ "$up" = "$target" ] && up=
            if how=$(_worksweep_landed "$repo" "$br" "$target"); then :
            elif [ -n "$up" ] && git -C "$repo" merge-base --is-ancestor "$br" "$up" &&
                how=$(_worksweep_landed "$repo" "$up" "$target"); then how="upstream $how"
            elif how=$(_worksweep_mr_merged "$api" "$br" "$(git -C "$repo" rev-parse "$br")"); then :
            else
                echo "keep   $wt [$br]"
                continue
            fi

            if [ -n "$(git -C "$wt" status --porcelain | awk -v noise=" ${WORKSWEEP_NOISE-package-lock.json} " \
                '{ n = split(substr($0, 4), p, "/") } $1 == "??" || !index(noise, " " p[n] " ")')" ]; then
                echo "dirty  $wt [$br] ($how)"
                continue
            fi
            if tmux has-session -t "=${repo}/${br}" 2>/dev/null ||
                [ -n "$(printf '%s\n' "$cwds" | awk -v w="$wt" '$0 == w || index($0, w "/") == 1')" ]; then
                echo "busy   $wt [$br] ($how)"
                continue
            fi
            for d in ${WORKSWEEP_KEEP_DIRS-scratch}; do
                [ -n "$(ls -A "$wt/$d" 2>/dev/null)" ] && kept="$kept $d/"
            done

            echo "remove $wt [$br] ($how${kept:+, archives$kept})"
            [ "$apply" = "--apply" ] || continue
            if [ -n "$kept" ]; then
                dest="$archive/${br//\//-}"
                [ -e "$dest" ] && dest="$dest-$(date +%Y%m%d%H%M%S)"
                mkdir -p "$dest" || continue
                for d in $kept; do mv "$wt/$d" "$dest/" || continue 2; done
            fi
            # --force only drops WORKSWEEP_NOISE edits; anything else returned "dirty" above
            git -C "$repo" worktree remove --force "$wt" && git -C "$repo" branch -D "$br"
        done
}

# FOS development config helper
function conf-fos-model() {
    CONFIG_BUILD_GUI_ARTIFACTS=y ./Configure -m $1 -dy -v $(git rev-parse --abbrev-ref HEAD)
}

# Prompt: hostname in the same accent as the tmux bar (orange on the Mac,
# lavender on the dev server). Set last so it wins over bashrc_osx.
if [ "$(uname)" = Darwin ]; then host_color='1;38;2;209;154;102'; else host_color='1;38;2;180;190;254'; fi
PS1="\[\e[${host_color}m\]\h\[\e[m\] \[\e[34m\]\w\[\e[m\] \\\$ "
unset host_color

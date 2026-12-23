# Skyline Neon prompt. Uses the terminal's ANSI palette, so the colors come from
# the Terminal profile / VS Code theme.
#
#   ~/Developer/Personal/mac-tools  main ●
#   ❯                                (magenta; red after a failed command)

autoload -Uz vcs_info add-zsh-hook
setopt PROMPT_SUBST

zstyle ':vcs_info:*' enable git
zstyle ':vcs_info:git:*' check-for-changes true
zstyle ':vcs_info:git:*' unstagedstr ' %F{yellow}●%f'
zstyle ':vcs_info:git:*' stagedstr ' %F{green}●%f'
zstyle ':vcs_info:git:*' formats ' %F{magenta}%b%f%c%u'
zstyle ':vcs_info:git:*' actionformats ' %F{magenta}%b%f %F{red}%a%f%c%u'

_skyline_precmd() { vcs_info }
add-zsh-hook precmd _skyline_precmd

# A blank line between commands keeps output readable.
_skyline_spacer() { [[ -n $_skyline_drawn ]] && print; _skyline_drawn=1 }
add-zsh-hook precmd _skyline_spacer

PROMPT=$'%B%F{cyan}%3~%f%b${vcs_info_msg_0_}\n%(?.%F{magenta}.%F{red})❯%f '
RPROMPT='%F{8}%(1j.%j bg  .)%*%f'

# Kubetail

Bash script that enables you to aggregate (tail/follow) logs from multiple pods into one stream.
This is the same as running "kubectl logs -f <pod>" but for multiple pods.

## Installation

Just download the [kubetail](https://raw.githubusercontent.com/johanhaleby/kubetail/master/kubetail) file (or any of the [releases](https://github.com/johanhaleby/kubetail/releases)) and you're good to go.

kubetail needs bash and kubectl. It also uses `ps` to find the processes it started, so that it can stop them when it exits. Without `ps`, which some minimal container images leave out, kubetail stops its whole process group instead, which also stops the script that ran it.

### Homebrew

You can also install kubetail using [brew](https://brew.sh/):

	$ brew tap johanhaleby/kubetail
	$ brew install johanhaleby/kubetail/kubetail

It's also possible to install kubetail abbreviated to `kt` by using the `--with-short-names` suffix:

	$ brew install johanhaleby/kubetail/kubetail --with-short-names

The tap must be installed before using `--with-short-names`. Homebrew cannot recognise formula-specific options before it has loaded the formula from the tap.

Note that you may need to run `compinit` for zsh to pick-up the changes in competition after having upgraded from the non abbreviated installation.

Use `brew install --HEAD johanhaleby/kubetail/kubetail` to install the latest (unreleased) version.

### ASDF

You can install kubetail using the [asdf](https://github.com/asdf-vm/asdf) version manager.

```
asdf plugin-add kubetail https://github.com/janpieper/asdf-kubetail.git
asdf install kubetail <version>
```

To find out the available versions to install, you can run the following command:

```
asdf list-all kubetail
```

### ZSH plugin

If you're using a ZSH plugin manager, you can install `kubetail` as a plugin.

#### Antigen

If you're using [Antigen](https://github.com/zsh-users/antigen):

1. Add `antigen bundle johanhaleby/kubetail` to your `.zshrc` where you've listed your other plugins.
2. Close and reopen your Terminal/iTerm window to **refresh context** and use the plugin. Alternatively, you can run `antigen bundle johanhaleby/kubetail` in a running shell to have `antigen` load the new plugin.

#### oh-my-zsh

If you're using [oh-my-zsh](github.com/robbyrussell/oh-my-zsh):

1. In the command line, change to _oh-my-zsh_'s custom plugin directory :

    `cd ~/.oh-my-zsh/custom/plugins/`

2. Clone the repository into a new `kubetail` directory:

    `git clone https://github.com/johanhaleby/kubetail.git kubetail`

3. Edit your `~/.zshrc` and add `kubetail` – same as clone directory – to the list of plugins to enable:

    `plugins=( ... kubetail )`

4. Then, restart your terminal application to **refresh context** and use the plugin. Alternatively, you can source your current shell configuration:

    `source ~/.zshrc`

#### zgen

If you're using [zgen](https://github.com/tarjoilija/zgen):

1. Add `zgen load johanhaleby/kubetail` to your `.zshrc` along with your other `zgen load` commands.
2. `zgen reset && zgen save`

### Completion

The easiest option is to install kubetail from homebrew to dynamically display the pods names on `$ kubetail <tab>`. Alternatively install any of the [completion scripts](completion/) (bash/zsh/fish) manually. For example:
* On Ubuntu, download the [kubetail.bash](https://raw.githubusercontent.com/johanhaleby/kubetail/master/completion/kubetail.bash) script and execute it in your `~/.bash_completion` file `source $HOME/kubetail/completion/kubetail.bash`. 
* On Mac with zsh copy the [kubetail.zsh](https://raw.githubusercontent.com/johanhaleby/kubetail/master/completion/kubetail.zsh) script to `/usr/local/share/zsh/site-functions/_kubetail`.
* On Mac with fish copy the [kubetail.fish](https://raw.githubusercontent.com/johanhaleby/kubetail/master/completion/kubetail.fish) script to `~/.config/fish/completions/`.

Don't forget to restart your terminal afterwards.

## Usage

First find the names of all your pods:

	$ kubectl get pods

This will return a list looking something like this:

```bash
NAME                   READY     STATUS    RESTARTS   AGE
app1-v1-aba8y          1/1       Running   0          1d
app1-v1-gc4st          1/1       Running   0          1d
app1-v1-m8acl  	       1/1       Running   0          6d
app1-v1-s20d0  	       1/1       Running   0          1d
app2-v31-9pbpn         1/1       Running   0          1d
app2-v31-q74wg         1/1       Running   0          1d
my-demo-v5-0fa8o       1/1       Running   0          3h
my-demo-v5-yhren       1/1       Running   0          2h
```

To tail the logs of the two "app2" pods in one go simply do:

	$ kubetail app2

To tail only a specific container from multiple pods specify the container like this:

	$ kubetail app2 -c container1

You can repeat `-c` to tail multiple specific containers:

	$ kubetail app2 -c container1 -c container2

To tail multiple applications at the same time separate them by comma:

	$ kubetail app1,app2

For advanced matching you can use regular expressions:

	$ kubetail "^app1|.*my-demo.*" --regex
	
To tail logs within a specific namespace, make sure to append the namespace flag *after* you have provided values for containers and applications:

	$ kubetail app2 -c container1 -n namespace1

kubetail starts with the last 10 lines of each container and then follows the logs. Use `--tail` for another number of lines, `--tail -1` for all of them, or `--since` for a time range such as `--since 1h`, which shows every line of that hour:

	$ kubetail app2 --since 1h

Supply `-h` for help and additional options:

	$ kubetail -h

## Watching

While kubetail follows the logs, it looks for new pods and containers every 2 seconds and tails them too, with their whole log. That covers pods that a deployment rolls out, a scaled-up replica set or a job that starts later. A later stream is announced on stderr as `+ <pod> <container>`, so it doesn't mix with the log lines on stdout. When no pod matches at the start, kubetail waits for one, and shows the whole log of the pods that come:

	$ kubetail app2
	Waiting for pods matching app2

Since more pods can come, kubetail keeps running until you press Ctrl+C. Turn watching off with `-w false` or `KUBETAIL_WATCH=false`. Then kubetail tails the pods that match when it starts, exits with 1 when none does, and stops once all of its streams have ended. Watching is also off with `-f false`, `-p` and `-d`.

## Colors

By using the `-k` argument you can specify how kubetail makes use of colors (only applicable when tailing multiple pods).

| Value   |     Description  |
|----------|---------------|
| pod | Only the pod name is colorized but the logged text is using the terminal default color |
| line | The entire line is colorized (default) |
| false | Don't colorize the output at all |
   
Example:

	$ kubetail app2 -k false

Colors are on whenever `$TERM` supports them, also when the output is piped, so `kubetail app2 | grep error` and `kubetail app2 | less -R` keep them. To turn them off:

- `-k false` for one run, for example when you write the logs to a file
- `KUBETAIL_COLORED_OUTPUT=false` for every run
- `NO_COLOR=1`, the [convention](https://no-color.org) that many command line tools follow

`-k` and `KUBETAIL_COLORED_OUTPUT` win over `NO_COLOR`.

When grep highlights a match it resets the colors after it, so the rest of that line loses its color. Use `grep --color=never` to keep the line colors, or `-k pod` to color only the pod names and keep grep's highlighting:

	$ kubetail app2 | grep --color=never error
	$ kubetail app2 -k pod | grep error

If you find that some colors are difficult to see then they can be skipped by supplying the color index either to the `-z` flag or by setting the `KUBETAIL_SKIP_COLORS` environment variable (either choice could be comma separated). To find the color index you'd like to skip more easily, set the `-i` flag to `true` (`-i true`) or set the `KUBETAIL_SHOW_COLOR_INDEX` environment variable to `true` (`KUBETAIL_SHOW_COLOR_INDEX=true`). This will print the color index as a prefix to the pod name (e.g. `[3:my-pod-12341] some log` where `3` is the index of the color). This is also helpful if you suffer from color blindness since the index will always be printed with the default terminal color.
	
## Filtering / Highlighting etc

kubetail itself doesn't have filtering or highlighting capabilities built-in. If you're on MacOSX I recommend using [iTerm2](https://www.iterm2.com/) which allows for continuous highlighting of search terms, good scrolling capabilities and multitab arrangements. Another useful feature of iTerm2 is the "timeline" (`cmd` + `shift` + `e`) which lets you display a timeline in your own local timezone next to the logs (that are typically in UTC). 

If you're not using iTerm2 or think that kubetail is lacking in features there's a [fork](https://github.com/aks/kubetail) of kubetail made by [Alan Stebbens](https://github.com/aks) that allows for richer configuration and uses [multitail](https://www.vanheusden.com/multitail/) and [bash-lib](https://github.com/aks/bash-lib). Alan has been kind enough to provide a pull request but my current thinking is that I'd like kubetail to stay simple and small and not use any dependencies.

## Environment

kubetail can take default option values from environment variables matching the option name.

    KUBETAIL_PREVIOUS
    KUBETAIL_SINCE
    KUBETAIL_NAMESPACE
    KUBETAIL_FOLLOW
    KUBETAIL_PREFIX
    KUBETAIL_LINE_BUFFERED
    KUBETAIL_COLORED_OUTPUT
    KUBETAIL_TIMESTAMPS
    KUBETAIL_JQ_SELECTOR
    KUBETAIL_SKIP_COLORS
    KUBETAIL_TAIL
    KUBETAIL_SHOW_COLOR_INDEX
    KUBETAIL_WATCH
    KUBETAIL_WATCH_INTERVAL (seconds between the looks for new pods, 2 by default)

## Changes in 2.0.0

- kubetail watches for new pods and containers while it follows the logs, and tails restarted containers again (see [Watching](#watching)). `-w false` turns this off.
- When no pod matches, kubetail waits for one instead of exiting with 1, and a pod that comes later shows its whole log. `-w false` keeps the old behaviour.
- kubetail starts with the last 10 lines of each container, instead of the last 10 seconds.
- A pending pod is tailed once one of its containers has started, for example its init container. Pods that have failed or succeeded are left out.
- `-c` tails only the pods that have the container. Without watching, kubetail exits with 1 when no pod has it.
- With `-w false`, kubetail stops once all of its streams have ended. Before, it kept running, and on macOS `tail` used a whole CPU core.
- kubetail stops when its output is closed, as with `kubetail app2 | head`.
- kubetail uses the kubectl context that was current when it started, also after you switch contexts.
- `NO_COLOR` turns the colors off.
- A search term that grep can't use, such as `'['` with `-e regex`, exits with 1.
- Ctrl+C ends kubetail by SIGINT, so in `kubetail app2; next` the shell doesn't run `next`.
- When a stream stops while its container still runs, kubetail resumes it from the last time it saw it running, so a few lines can show twice. A stream that keeps failing is retried after 2, 4, 8 and up to 60 seconds.
- Many bug fixes, see the closed issues.

## Development

The tests use [bats](https://github.com/bats-core/bats-core) and run on GitHub Actions for every pull request.

The unit tests in `test/unit` use a fake `kubectl` (`test/helpers/kubectl`) and need no cluster. Run them with:

    $ bats test/unit

The integration tests in `test/integration` run kubetail against the cluster of the current kubectl context, for example one made with [kind](https://kind.sigs.k8s.io/). They create and delete the `kubetail-it` namespace:

    $ kind create cluster
    $ KUBETAIL_INTEGRATION=1 bats test/integration

Known bugs have a skipped test in `test/unit/known-bugs.bats` that links to the issue. Remove the `skip` line when fixing the bug.

## More

Pull requests are very welcome!

See also: http://code.haleby.se/2015/11/13/tail-logs-from-multiple-pods-simultaneously-in-kubernetes/

<a href="https://www.buymeacoffee.com/johanhaleby" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/arial-blue.png" alt="Buy Me A Coffee" style="height: 42px !important;width: 180px !important;" height="42px" width="180px"></a>

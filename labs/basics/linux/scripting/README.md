# A little scripting: variables, loops and exit codes

## Introduction

**What a script is for.** Later labs ask you to ping five loopbacks in a row, or to repeat a
test every second while you break a link. Typing each command by hand is slow, and easy to get
wrong. The shell can repeat commands for you, and decide what to do next from whether each one
worked.

**Where bash came from.** Bash's manual lists Brian Fox, of the Free Software Foundation, and Chet Ramey, of Case Western Reserve University, as its authors, and describes it as a reimplementation and extension of the Bourne shell, the historical Unix command language interpreter ([bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html)). Chet Ramey maintains it as part of the GNU Project ([Bash home page](https://tiswww.case.edu/php/chet/bash/bashtop.html)).

**Where this lab fits.** This is the last lab of the series "Linux network tools for labs", after
`basics-linux-network-commands`, `basics-linux-tcpdump` and `basics-linux-socat`. After it, the
module turns to the packets themselves, starting with `basics-reading-headers-encapsulation`.

## Before you start

- `shell-first-steps-files-and-pipes`: `>`, pipes and `grep`.
- `shell-first-steps-users-processes`: permissions and `chmod`.
- The lab on socat and nc: what a listening port is, and why a closed port refuses a connection.

## Scenario

Later labs ask you to ping five loopbacks in a row, or repeat a test every second while you break a link, and they write it as one line with a `for` loop. The setup scripts behind every lab are shell scripts too. In this last lab of the series you learn just enough bash to read and write those lines: variables, loops, exit codes, and a script file that takes arguments.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1`; `eth2` `192.168.3.10/24` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

`192.168.2.99` is an unused address on `h2`'s network: nothing answers there.

## Concepts for this lab

### A script is commands you would have typed

The shell runs a file of commands exactly as if you had typed them, line by line. Anything you can do at the prompt, you can save and repeat. The few extra pieces below make that useful.

The shell in these labs is Bash.

### Variables

A **variable** is a name for a value. You set it with `name=value` (no spaces around `=`) and use it with `$name`. The shell replaces `$name` with the value **before** the command runs.

| Write | The command sees |
|---|---|
| `server=192.168.2.10` then `ping $server` | `ping 192.168.2.10` |
| `echo "server is $server"` | `server is 192.168.2.10`: double quotes allow `$` |
| `echo 'server is $server'` | `server is $server`: single quotes keep text exactly |
| `$(command)` | the command's output, e.g. `echo "now $(date +%T)"` |

Put variables in double quotes (`"$ip"`), so a value with a space in it stays one argument.

### Exit codes

Every command ends with an **exit code**, a number the shell keeps in `$?`. `0` means success; anything else means failure, and the number says which kind. This is how scripts, and the PYITE **Checks**, tell whether something worked, without reading its output.

| Command | Exit code | Why |
|---|---|---|
| `ping -c1 -W1 192.168.2.10` | `0` | a reply came back |
| `ping -c1 -W1 192.168.2.99` | `1` | no reply |
| `grep -q word file` | `0` found, `1` not found | |

Two operators use the exit code directly: `a && b` runs `b` only if `a` succeeded; `a || b` runs `b` only if `a` failed. `if a; then b; else c; fi` is the long form.

### Loops

A `for` loop runs the same commands once for each word in a list, with a variable set to each word in turn:

```mermaid
flowchart TD
  S["for ip in A B C"] --> N{"words<br/>left?"}
  N -- yes --> V["ip = next word"]
  V --> B["run the body<br/>(between do and done)"]
  B --> N
  N -- no --> E["done: carry on"]
```

`while` loops run as long as a command succeeds, for example `while true; do date; sleep 1; done` until you press Ctrl+C. Later labs use `for i in $(seq 1 10)` to count, and `sleep 1` to pace a loop.

### Script files and arguments

A script file starts with a **shebang** line, `#!/bin/bash`, which names the program that runs it. To run it as `./sweep.sh` it needs the `x` permission (`chmod +x`, `shell-first-steps-users-processes`). Inside, `$1`, `$2` are the arguments it was given, `"$@"` is all of them, and `$#` how many.

## Part 1 — Variables and loops

### The idea

Checking four addresses by hand is four commands and four outputs to read. A loop is one line that you can repeat after every change, and its output is short enough to compare at a glance. The `for` loop recurs throughout the course's later labs.

### See it

A variable first:

```bash on:h1
server=192.168.2.10
echo $server
echo "the server is $server"
echo 'the server is $server'
```

```text
192.168.2.10
the server is 192.168.2.10
the server is $server
```

A loop that only prints, so you can see it step through the list:

```bash on:h1
for ip in 192.168.1.1 192.168.2.1 192.168.2.10 192.168.2.99; do echo "checking $ip"; done
```

```text
checking 192.168.1.1
checking 192.168.2.1
checking 192.168.2.10
checking 192.168.2.99
```

Now one that does work. `ping`'s output goes to `/dev/null`, a file that throws away whatever is written to it, because only its exit code matters here:

```bash on:h1
for ip in 192.168.1.1 192.168.2.1 192.168.2.10 192.168.2.99; do
  if ping -c1 -W1 "$ip" > /dev/null; then echo "$ip up"; else echo "$ip down"; fi
done
```

```text
192.168.1.1 up
192.168.2.1 up
192.168.2.10 up
192.168.2.99 down
```

```show
title: "The for loop, one address at a time"
text: "Simulated: the sweep loop on h1. Live mode animates your real pings on h1–r1 as the loop runs."
live: {link: "h1:eth1", filter: "icmp", match: "request|reply", label: "ping", color: "#e8590c"}
tables:
  "h1: loop output":
    columns: [ip, ping exit code, prints]
    rows: []
simulate:
  - caption: "ip=192.168.1.1: r1's eth1 answers. ping exits 0, so if prints up."
    send:
      - {path: [h1, r1], label: "echo .1.1", color: "#e8590c"}
      - {path: [r1, h1], label: "reply", color: "#c2255c", at: 0.7}
    tables: {"h1: loop output": {set: [["192.168.1.1", "0", "up"]]}}
  - caption: "ip=192.168.2.1: r1 owns this address too, so r1 answers."
    send:
      - {path: [h1, r1], label: "echo .2.1", color: "#e8590c"}
      - {path: [r1, h1], label: "reply", color: "#c2255c", at: 0.7}
    tables: {"h1: loop output": {set: [["192.168.2.1", "0", "up"]]}}
  - caption: "ip=192.168.2.10: r1 forwards the request to h2, and h2 replies."
    send:
      - {path: [h1, r1, h2], label: "echo .2.10", color: "#e8590c"}
      - {path: [h2, r1, h1], label: "reply", color: "#c2255c", at: 1.4}
    tables: {"h1: loop output": {set: [["192.168.2.10", "0", "up"]]}}
  - caption: "ip=192.168.2.99: r1 asks with ARP on h2's network and gets no answer, so it can't deliver. After -W1, one second, ping exits 1 and if prints down."
    send:
      - {path: [h1, r1, h2], label: "echo .2.99", color: "#e8590c", drop: "no host .99"}
    tables: {"h1: loop output": {set: [["192.168.2.99", "1", "down"]]}}
```

```show
title: The loop's output, line by line
text: The same sweep as it ran on h1. Each pass of the loop prints one line.
simplifies: Output from the lab's own run; the last line is shown on its own step. In step 2 the same four addresses are cut to "…" so the command fits on one line.
scene: {type: terminal, host: "root@h1", prompt: "#", from: "basics-linux-scripting, bash on pyite/host"}
simulate:
  - caption: A loop that only prints shows the order. The variable ip takes each address in the list, left to right.
    run:
      cmd: for ip in 192.168.1.1 192.168.2.1 192.168.2.10 192.168.2.99; do echo "checking $ip"; done
      out: |
        checking 192.168.1.1
        checking 192.168.2.1
        checking 192.168.2.10
        checking 192.168.2.99
      hl: {"checking 192.168.1.1": info}
  - caption: "With ping inside the loop, if checks whether ping worked (its exit code). The first three addresses answer."
    run:
      cmd: |-
        for ip in …; do if ping -c1 -W1 "$ip" > /dev/null; then echo "$ip up"; else echo "$ip down"; fi
        done
      out: |
        192.168.1.1 up
        192.168.2.1 up
        192.168.2.10 up
      hl: {"192.168.2.10 up": ok}
  - caption: 192.168.2.99 doesn't answer within -W1, one second. ping exits 1, so else prints down.
    run:
      out: "192.168.2.99 down"
      hl: {"192.168.2.99 down": bad}
```

**Predict.** If you put `> /root/answers/sweep.txt` after `done`, what will appear on the screen, and what will the file hold?

**Task 1.** Run the same loop with its output saved into `/root/answers/sweep.txt`, then show the file:

```bash on:h1
for ip in 192.168.1.1 192.168.2.1 192.168.2.10 192.168.2.99; do
  if ping -c1 -W1 "$ip" > /dev/null; then echo "$ip up"; else echo "$ip down"; fi
done > /root/answers/sweep.txt
cat /root/answers/sweep.txt
```

### What happened

The shell set `ip` to each address in turn and ran the body. `if` looked only at `ping`'s exit code: 0 printed `up`, anything else `down`. `192.168.2.99` took about a second, the `-W1` wait. Redirecting after `done` sent the output of the whole loop into the file at once, so nothing appeared on the screen. The same shape fills later labs: `for ip in 10.255.0.2 10.255.0.3; do ping -c2 -W1 $ip; done` after a routing change.

<details class="deeper"><summary>Going deeper: three more loop shapes the course uses</summary>

- **Counting.** `for i in $(seq 1 5)` runs `seq`, which prints 1 to 5, and loops over its output.
  bash also has a built-in shorthand, `{1..5}`, expanded by the shell itself:
  `for i in {1..5}; do ping -c1 -W1 10.255.0.$i; done` pings five loopbacks.
- **Reading lines.** `while read ip; do ...; done < hosts.txt` runs the body once for every line of
  a file, with the line in `$ip`. It is the safe way to loop over a list longer than you want to
  type, or over another command's output: `ip -br addr | while read name state rest; do ...; done`
  splits each line into words, putting the first in `name`, the second in `state` and everything
  else in `rest`.
- **In parallel.** A loop runs one ping after another, so ten dead addresses take ten seconds.
  Ending the body with `&` starts each one in the background, and `wait` after `done` pauses until
  all of them have finished: `for ip in ...; do ping -c1 -W1 "$ip" > /dev/null && echo "$ip up" & done; wait`.
  The results then arrive in whatever order the replies do.

</details>

```quiz
question: "In for ip in 192.168.1.1 192.168.2.10; do ...; done, what is $ip during the second run of the body?"
choices:
  - text: "192.168.2.10: the shell sets the variable to each word of the list in turn"
    correct: true
    why: "The body runs once per word, with $ip replaced by that word."
  - text: "Both addresses at once"
    why: "A for loop takes one word per pass."
  - text: "The literal text $ip"
    why: "The shell replaces $ip with the variable's value before running each command."
```

```quiz
question: "The loop's ping output goes to /dev/null. Why does the if still know whether it worked?"
choices:
  - text: "if reads ping's exit code, not its printed output"
    correct: true
    why: "0 means success, anything else failure; /dev/null only throws away the text."
  - text: "/dev/null passes the result on to if"
    why: "/dev/null discards everything written to it."
  - text: "if reads the TTL"
    why: "if knows nothing about ping's output; only the exit code."
```

## Part 2 — Exit codes

### The idea

A script can't read "100% packet loss" the way you do. It reads exit codes. Knowing them also explains the lab **Checks**: each one runs a command and looks at what comes back.

```mermaid
flowchart LR
  P["ping -c1 ..."] --> Q{"exit code"}
  Q -- "0" --> A["&& runs"]
  Q -- "not 0" --> O["|| runs"]
```

```show
title: "$? after each command"
text: echo $? prints the exit code of the command just before it. && and || act on the same code.
simplifies: Output from the lab's own run. Your grep line prints 0 if you added web to /etc/hosts earlier in the course.
scene: {type: terminal, host: "root@h1", prompt: "#", from: "basics-linux-scripting, bash on pyite/host"}
simulate:
  - caption: ping h2 gets a reply. Exit code 0 means success.
    run:
      cmd: ping -c1 -W1 192.168.2.10 > /dev/null; echo $?
      out: "0"
      hl: {"0": ok}
  - caption: ping 192.168.2.99 gets nothing back within a second. Exit code 1.
    run:
      cmd: ping -c1 -W1 192.168.2.99 > /dev/null; echo $?
      out: "1"
      hl: {"1": bad}
  - caption: grep -q finds no match and exits 1; ls of a missing file does too. No packet is involved; every command sets $?.
    run:
      cmd: grep -q web /etc/hosts; echo $?; ls /nosuch 2> /dev/null; echo $?
      out: |
        1
        1
      hl: {"1": bad}
  - caption: "&& runs the next command only after a 0: the ping succeeded, so echo runs."
    run:
      cmd: ping -c1 -W1 192.168.2.10 > /dev/null && echo "h2 answers"
      out: "h2 answers"
      hl: {"h2 answers": ok}
  - caption: "|| runs the next command only after anything else: this ping failed, so echo runs."
    run:
      cmd: ping -c1 -W1 192.168.2.99 > /dev/null || echo "192.168.2.99 does not answer"
      out: "192.168.2.99 does not answer"
      hl: {"192.168.2.99 does not answer": warn}
```

### See it

`echo $?` prints the exit code of the command just before it, so it must come straight after:

```bash on:h1
ping -c1 -W1 192.168.2.10 > /dev/null; echo $?
ping -c1 -W1 192.168.2.99 > /dev/null; echo $?
grep -q web /etc/hosts; echo $?
ls /nosuch 2> /dev/null; echo $?
```

```text
0
1
1
1
```

Your `grep` line prints `0` if you added `web` to `/etc/hosts` in `shell-first-steps-users-processes`. `&&` and `||` act on the same codes:

```bash on:h1
ping -c1 -W1 192.168.2.10 > /dev/null && echo "h2 answers"
ping -c1 -W1 192.168.2.99 > /dev/null || echo "192.168.2.99 does not answer"
```

```text
h2 answers
192.168.2.99 does not answer
```

**Predict.** `curl` uses different exit codes for different failures. Nothing listens on Transmission Control Protocol (TCP) port 9999 on `h2`, so `h2`'s kernel refuses the connection (you saw this in the lab on socat and nc). Will `curl`'s exit code be `1`, like `ping`'s, or something else?

**Task 2.** Run `curl` against port 9999 on `h2`, and write its exit code into `/root/answers/curl-exit`:

```bash on:h1
curl -s -m 3 http://192.168.2.10:9999/
echo $?
echo YOUR-ANSWER > /root/answers/curl-exit
```

### What happened

`curl` printed nothing (`-s` silences it) but its exit code carried the reason. Programs choose their own codes beyond 0; `curl --help` lists them, and `7` means it could not connect. A timeout would have been `28`. When a script needs to tell "refused" from "no answer", the exit code is how; `echo $?` must come straight after, because every command, even `echo`, sets a new `$?`.

<details class="deeper"><summary>Going deeper: exit codes the shell itself sets, and the pipeline trap</summary>

Programs pick their own non-zero codes, but a few values are set by the shell and mean the same
everywhere:

| Code | Means |
|---|---|
| `126` | the file was found but couldn't be run (no `x` permission), as in Task 3 |
| `127` | command not found: a typo, or a program missing from `PATH` |
| `128 + n` | ended by signal `n`: `130` after Ctrl+C (signal 2), `137` after `kill -9`, `143` after `kill` (`shell-first-steps-users-processes`) |

A **pipeline's** exit code is the exit code of its *last* command. `ping -c1 -W1 192.168.2.99 | grep
ttl` fails at `ping`, and `grep` finds no reply line either, so you get `1`; swap `grep` for `cat` and the pipeline
"succeeds" even though the ping didn't. Two shell settings fix the common traps in a script:

- `set -o pipefail` makes a pipeline fail if *any* command in it fails.
- `set -e` stops the script at the first command that fails, instead of carrying on with bad
  results. Commands tested by `if`, `&&` or `||` are exempt, because there failure is expected.

Some scripts start with `set -eo pipefail` right under the shebang for that reason.

</details>

```quiz
question: "curl -s http://192.168.2.10:9999/ exits with 7. What happened?"
choices:
  - text: "It couldn't connect: h2's kernel refused, because nothing listens on 9999"
    correct: true
    why: "curl chooses its own codes beyond 0. A timeout would have been 28."
  - text: "It fetched 7 bytes"
    why: "The exit code says how it ended, not how much it got."
  - text: "The page returned an error 7"
    why: "No page was fetched; there was no connection."
```

```quiz
question: "ping -c1 -W1 192.168.2.99 && echo up || echo down prints down. Why?"
choices:
  - text: "ping exited non-zero, so && skipped echo up and || ran echo down"
    correct: true
    why: "&& runs on exit code 0, || runs on anything else."
  - text: "|| always runs last"
    why: "It runs only if what came before failed."
  - text: "echo up failed"
    why: "echo up never ran; ping's failure skipped it."
```

## Part 3 — A script file

### The idea

A loop you need again belongs in a file. Then it has a name, it can take addresses as arguments, and others can read it. Every PYITE host was set up by such a file. Read the one that set up `h1`:

```bash on:h1
cat /pyite-init.sh
```

```text
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# the second link to r1 stays down and unaddressed until lab 1
ip link set eth2 mtu 1500
ip link set eth2 down
# a background job that pings h2 every 5 seconds and logs each reply (labs 2 and 3 use it)
cd / && setsid nohup ping -D -i 5 192.168.2.10 > /var/log/pinger.log 2>&1 < /dev/null &
```

Every line is something you met in this series: `ip` commands, comments, redirection and a background job. The script that starts `h2`'s listeners, `/usr/local/bin/nf-services`, uses a `for` loop over the ports in a variable to start one `socat` per port; read it with `cat` and you will recognize most of it.

```mermaid
flowchart LR
  F["sweep.sh<br/>#!/bin/bash"] -- "chmod +x" --> X["runnable"]
  X -- "./sweep.sh A B" --> L["for ip in &quot;$@&quot;<br/>A, then B"]
```

```show
title: "From a text file to a running script"
text: "Task 3 on h1, as one real run printed it: the file, the refusal, chmod +x, and the sweep."
simplifies: "From a run of this lab (bash 5.2.26 on h1). The here-document is cut to its first line; bash's Not a tty notice is left out."
scene: {type: terminal, host: "root@h1", prompt: "#", from: "basics-linux-scripting: Task 3 typed on h1, bash 5.2.26"}
simulate:
  - caption: "cat with a here-document writes the file. ls -l shows its permissions: read and write for root, read for everyone else, and no x anywhere."
    run:
      cmd: "cat > /root/answers/sweep.sh << 'EOF' …\nls -l /root/answers/sweep.sh"
      out: "-rw-r--r--    1 root     root           212 Dec 21 15:10 /root/answers/sweep.sh"
      hl: {"-rw-r--r--": warn}
  - caption: "Without x the kernel refuses to run it. bash reports Permission denied, and the exit code is 126: found, but couldn't be run."
    run:
      cmd: '/root/answers/sweep.sh 192.168.2.10; echo "exit $?"'
      out: |
        bash: /root/answers/sweep.sh: Permission denied
        exit 126
      hl: {"Permission denied": bad, "exit 126": bad}
  - caption: chmod +x adds x for the owner, the group and everyone else.
    run:
      cmd: chmod +x /root/answers/sweep.sh; ls -l /root/answers/sweep.sh
      out: "-rwxr-xr-x    1 root     root           212 Dec 21 15:10 /root/answers/sweep.sh"
      hl: {"-rwxr-xr-x": ok}
  - caption: "Now the kernel reads the first line, #!/bin/bash, and starts bash with the file. bash sets $@ to the two addresses, and the loop prints one line for each."
    run:
      cmd: '/root/answers/sweep.sh 192.168.2.10 192.168.2.99; echo "exit $?"'
      out: |
        192.168.2.10 up
        192.168.2.99 down
        exit 0
      hl: {"192.168.2.10 up": ok, "192.168.2.99 down": warn}
```

**Predict.** A new file is created without the `x` permission. What happens if you try to run it as `/root/answers/sweep.sh` before `chmod +x`?

**Task 3.** Save the sweep as a script that checks the addresses you give it. Write the file in one step with a here-document (everything up to the line `EOF` goes into the file), make it runnable, and try it:

```bash on:h1
cat > /root/answers/sweep.sh << 'EOF'
#!/bin/bash
# sweep.sh: ping each address given as an argument once and say whether it answered
for ip in "$@"; do
  if ping -c1 -W1 "$ip" > /dev/null; then
    echo "$ip up"
  else
    echo "$ip down"
  fi
done
EOF
ls -l /root/answers/sweep.sh
/root/answers/sweep.sh 192.168.2.10
chmod +x /root/answers/sweep.sh
/root/answers/sweep.sh 192.168.2.10 192.168.2.99
```

The first run fails with `Permission denied` (exit code 126). After `chmod +x`:

```text
192.168.2.10 up
192.168.2.99 down
```

You could also write the file with `vi` (`shell-first-steps-users-processes`). The quotes around `'EOF'` keep the shell from replacing `$ip` and `$@` while it writes the file.

### What happened

When you ran the file, the kernel read its first line, `#!/bin/bash`, and started bash with the file. Bash set `"$@"` to the two arguments, and the loop ran once for each. Without the `x` permission the kernel refused to run it, the same check that protects `/etc/shadow` in `shell-first-steps-users-processes`. You can now read every helper script in the course, and write the small loops the labs ask for.

<details class="deeper"><summary>Going deeper: why "$@" and quotes matter, shown with one bad value</summary>

The shell expands variables and *then* splits the result into words on spaces, and then expands
`*` and `?` into file names. Quotes switch both steps off. One value with a space in it shows the
difference:

| Script line | Called as `./x.sh "10.0.0.1 10.0.0.2"` (one argument) | Result |
|---|---|---|
| `for ip in "$@"` | `"$@"` gives each argument as it was passed | one loop pass, `ip` = `10.0.0.1 10.0.0.2` |
| `for ip in $@` | unquoted: split on spaces again | two passes, as if two arguments had been given |
| `ping -c1 "$ip"` | one argument to ping | ping complains about one strange host name |
| `ping -c1 $ip` | split into two arguments | ping receives two addresses and pings neither the way you meant |

`"$*"` is different again: all arguments glued into *one* word. In scripts you almost always want
`"$@"`. The rule that avoids nearly every one of these bugs is the one from Concepts: put every
variable in double quotes unless you have a reason not to. Running a value someone else supplied
through an unquoted variable is how "a host name" can become extra options, or with `eval`, extra
commands.

</details>

> **Think about it:** Your script prints `down` for any failure. How would you change it to say `refused` for a closed TCP port and `no answer` for silence, using `curl`'s exit codes?

```quiz
question: "Before chmod +x, running /root/answers/sweep.sh fails with Permission denied. Why?"
choices:
  - text: "A new file has no x permission, so the kernel refuses to run it"
    correct: true
    why: "The same permission check as /etc/shadow in `shell-first-steps-users-processes`, on the x letter. Exit code 126."
  - text: "The #!/bin/bash line is wrong"
    why: "It's read only once the kernel agrees to run the file."
  - text: "Only root may run scripts"
    why: "You are root; the missing x stops even root from executing it directly."
```

```quiz
question: "The here-document uses 'EOF' in quotes. What would happen without the quotes?"
choices:
  - text: "The shell would replace $ip and $@ while writing the file, so the script would lose them"
    correct: true
    why: "Quoting the delimiter keeps the text exactly as typed."
  - text: "Nothing different"
    why: "Unquoted, the shell expands variables in the here-document."
  - text: "The file would not be created"
    why: "It would be created, just with the variables already replaced (probably by nothing)."
```

## Summary

- A script is a file of commands that the shell runs line by line, as if you had typed them.
- The shell replaces a variable with its value before the command runs. Put variables in double quotes, so that a value with a space stays one argument.
- A for loop runs the same commands once for each word in a list. You used one to check a list of addresses and saved its output to a file.
- Every command ends with an exit code: 0 means success, and anything else is a failure whose number says which kind.
- The if statement and the operators && and || act on exit codes, not on printed output.
- Programs choose their own failure codes. You recorded the one that curl gives when it cannot connect.
- A script file needs a shebang line and the x permission. Your script takes the addresses to check as arguments.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Variable | A name for a value | Variables |
| Exit code | The number a command ends with; 0 means success | Exit codes |
| For loop | Runs the same commands once for each word in a list | Loops |
| While loop | Runs its commands for as long as a test command succeeds | Loops |
| Shebang | The first line of a script, which names the program that runs it | Script files and arguments |
| Argument | A value given to a script when it is called | Script files and arguments |
| Here-document | Lines typed in the shell that go into a file, up to a marker word | Part 3 — A script file |
| Pipeline exit code | By default, the exit code of the last command in the pipeline | Part 2 — Exit codes |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-linux-scripting
```

## Security lens

- A script runs with the full power of whoever runs it; a root script that someone else can edit is a way to become root.
- Variables without quotes are a classic bug and attack: a value with spaces or `;` in it can turn into extra arguments or extra commands.
- Notice it: `ls -l` on scripts that root runs; only root should have `w` on them.
- Stop it: keep scripts owned by root and not writable by others (`chmod 755`), quote every variable (`"$ip"`), and read a script before you run it.

## Further consideration

1. Why do you think `0` means success and non-zero means failure, the opposite of "true is 1" in many programming languages?
2. When would you rather write a loop at the prompt, and when save it as a script?

## Reference

- [GNU Bash manual](https://www.gnu.org/software/bash/manual/bash.html): §3.2.5.1 looping constructs, §3.4 parameters (`$1`, `$@`, `$#`), §3.5.3 parameter expansion, §3.6.6 here documents, §3.7.5 exit status (Parts 1 to 3)
- [curl exit codes](https://curl.se/libcurl/c/libcurl-errors.html): 7 for "couldn't connect", 28 for a timeout (Part 2)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): how the kernel runs a script through its `#!` line (Part 3)
- [GNU Bash manual, §3.2.3 Pipelines, §3.5.7 Word splitting, §4.3.1 The set builtin](https://www.gnu.org/software/bash/manual/bash.html): pipeline exit status, `pipefail`, `set -e`, and word splitting (Part 2 and 3 folds)
- [GNU Bash manual, §3.7.5 Exit status](https://www.gnu.org/software/bash/manual/bash.html#Exit-Status): 126, 127 and 128 + n (Part 2 fold)
- [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html), DESCRIPTION and AUTHORS: a reimplementation and extension of the Bourne shell; Brian Fox and Chet Ramey (Introduction)
- [Bash home page](https://tiswww.case.edu/php/chet/bash/bashtop.html): Chet Ramey is the current maintainer; Bash is part of the GNU Project (Introduction)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html), EXIT STATUS: 0 on success, 1 when no reply arrives, 2 on other errors (Part 2). [curl(1)](https://curl.se/docs/manpage.html), EXIT CODES: 7 failed to connect, 28 operation timeout (Part 2)

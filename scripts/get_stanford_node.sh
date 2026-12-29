### Finds or creates the interactive job (runs on sc via `ssh sc 'bash -s' < this`)
#
# The job runs a personal sshd (~/petri/sshd/start_sshd.sh) so SSH sessions live
# inside this job instead of being adopted into whatever job is newest on the node.
#
#   (no args)    print the node name
#   --endpoint   print node:port of the job's sshd (used by `Host interact` ProxyCommand)
JOB_NAME="👋-dhei-interact"
SSHD_DIR="$HOME/.ssh/interact_sshd"
MODE="${1:-}"

running_job() { squeue -h -u "$USER" -n "$JOB_NAME" -t R -o "%i %N" | head -1; }

# Prints the result for a running job (node, or node:port once the sshd is up).
emit() {
    local job_id="$1" node="$2"
    if [[ "$MODE" != "--endpoint" ]]; then
        echo "$node"
        return 0
    fi
    for _ in $(seq 60); do
        if [[ -s "$SSHD_DIR/port.$job_id" ]]; then
            echo "$node:$(cat "$SSHD_DIR/port.$job_id")"
            return 0
        fi
        squeue -h -j "$job_id" | grep -q . || break
        sleep 1
    done
    echo "Job $job_id on $node has no sshd port file ($SSHD_DIR/port.$job_id); see $SSHD_DIR/job-$job_id.log" >&2
    return 1
}

# Fast path: job already running.
read -r job_id node <<< "$(running_job)"
if [[ -n "$node" && "$node" != "(null)" ]]; then
    emit "$job_id" "$node"
    exit $?
fi

# Otherwise look for a pending one.
job_id=$(squeue -h -u "$USER" -n "$JOB_NAME" -t PD -o "%i" | head -1)

# If neither exists, submit a new job.
# jag-hi and john have PreemptMode=OFF, so the job can't be preempted/requeued
# (unlike sc-loprio). Slurm starts it in whichever partition has room first.
if [[ -z "$job_id" ]]; then
    mkdir -p "$SSHD_DIR"
    job_id=$(sbatch --parsable \
        --account=nlp \
        --partition=jag-hi,john \
        --job-name="$JOB_NAME" \
        --output="$SSHD_DIR/job-%j.log" \
        --wrap="bash $HOME/petri/sshd/start_sshd.sh")

    echo "Submitted Slurm job $job_id" >&2
fi

# Wait until the job is running.
while true; do
    node=$(squeue -h -j "$job_id" -t R -o "%N")

    if [[ -n "$node" && "$node" != "(null)" ]]; then
        emit "$job_id" "$node"
        exit $?
    fi

    if ! squeue -h -j "$job_id" | grep -q .; then
        echo "Job $job_id is no longer queued." >&2
        exit 1
    fi

    sleep 2
done

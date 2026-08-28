#!/usr/bin/env bash
set -euo pipefail

readonly ILBOT_ROOT=/data/ilbot
readonly BOT_CONFIG=/tmp/bot.conf

error() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

reject_newlines() {
    local name=$1
    local value=$2
    case "$value" in
        *$'\n'*|*$'\r'*) error "$name must not contain newlines" ;;
    esac
}

require_env() {
    local name=$1
    local value=${!name-}
    [ -n "$value" ] || error "$name is required"
    reject_newlines "$name" "$value"
}

validate_channels() {
    local raw=$1
    local channel
    local -a channels=()

    reject_newlines IRC_CHANNELS "$raw"
    read -r -a channels <<< "$raw"
    ((${#channels[@]} > 0)) || error "IRC_CHANNELS must contain at least one channel"

    for channel in "${channels[@]}"; do
        [[ "$channel" =~ ^#[^[:space:]]+$ ]] \
            || error "invalid IRC channel '$channel': expected # followed by non-whitespace characters"
        ((${#channel} <= 30)) \
            || error "invalid IRC channel '$channel': maximum length is 30 characters"
    done
}

require_initialized() {
    [ -f "$ILBOT_ROOT/config/backend.conf" ] \
        || error "ilbot has not been initialized"
}

escape_config_value() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//#/\\#}
    printf '%s' "$value"
}

initialize() {
    local name
    for name in DB_HOST DB_NAME DB_USER DB_PASSWORD IRC_CHANNELS; do
        require_env "$name"
    done
    validate_channels "$IRC_CHANNELS"

    local timezone=${ILBOT_TIMEZONE:-gmt}
    local protocol=${ILBOT_PROTOCOL:-http}
    local throttle=${ILBOT_THROTTLE:-0}
    local log_joins=${ILBOT_LOG_JOINS:-1}
    for name in ILBOT_TIMEZONE ILBOT_PROTOCOL ILBOT_THROTTLE ILBOT_LOG_JOINS; do
        reject_newlines "$name" "${!name-}"
    done

    [[ "$timezone" =~ ^(gmt|local)$ ]] \
        || error "ILBOT_TIMEZONE must be gmt or local"
    [[ "$protocol" =~ ^(http|https)$ ]] \
        || error "ILBOT_PROTOCOL must be http or https"
    [[ "$throttle" =~ ^[0-9]+$ ]] \
        || error "ILBOT_THROTTLE must be a nonnegative integer"
    [[ "$log_joins" =~ ^[01]$ ]] \
        || error "ILBOT_LOG_JOINS must be 0 or 1"

    if [ ! -f "$ILBOT_ROOT/config/backend.conf" ]; then
        [ ! -e "$ILBOT_ROOT" ] \
            || error "$ILBOT_ROOT exists but is not a complete ilbot installation"
        printf '==> Initializing ilbot\n'
        (
            cd /usr/src/ilbot
            ./install \
                --dbhost="$DB_HOST" \
                --dbport=3306 \
                --dbname="$DB_NAME" \
                --dbuser="$DB_USER" \
                --dbpass="$DB_PASSWORD" \
                --timezone="$timezone" \
                --prefix="$ILBOT_ROOT" \
                --no-use-apache \
                --language="$(cat /opt/ilbot-language)"
        )
    else
        printf '==> ilbot already initialized\n'
    fi

    DOCKER_ILBOT_ROOT="$ILBOT_ROOT" IRC_CHANNELS="$IRC_CHANNELS" perl -MDBI -MConfig::File -e '
        my $config = Config::File::read_config_file("$ENV{DOCKER_ILBOT_ROOT}/config/backend.conf");
        my $port = $config->{port} // 3306;
        my $dbh = DBI->connect(
            "DBI:mysql:database=$config->{database};host=$config->{host};port=$port",
            $config->{user},
            $config->{password},
            { RaiseError => 1, PrintError => 0, AutoCommit => 1 },
        );
        my $insert = $dbh->prepare("INSERT IGNORE INTO ilbot_channel (channel) VALUES (?)");
        $insert->execute($_) for split /\s+/, $ENV{IRC_CHANNELS};
        $dbh->disconnect;
    '

    cat > "$ILBOT_ROOT/config/www.conf" <<EOF
base_url = /
protocol = $protocol
static_path = $ILBOT_ROOT/static
throttle = $throttle
use_cache = 0
EOF

    ILBOT_LOG_JOINS="$log_joins" perl -0pi -e '
        s/^[ \t]*log_joins[ \t]*=.*(?:\n|\z)//mg;
        s/\s*\z/\n/;
        $_ .= "log_joins = $ENV{ILBOT_LOG_JOINS}\n";
    ' "$ILBOT_ROOT/config/backend.conf"

    cp /usr/src/ilbot/lines.plot "$ILBOT_ROOT/bin/lines.plot"
    mkdir -p "$ILBOT_ROOT/static/s/images/index"

    local locale
    locale=$(cat /opt/ilbot-locale)
    local marker="$ILBOT_ROOT/config/.docker-locale"
    local installed_locale=''
    [ ! -f "$marker" ] || installed_locale=$(cat "$marker")
    if [ "$installed_locale" != "$locale" ]; then
        local template
        for template in channel-index day footer index line linkblock search spam; do
            cp "/opt/ilbot-locales/$locale/template/$template.tmpl" \
                "$ILBOT_ROOT/config/template/$template.tmpl"
        done
        rm -f "$ILBOT_ROOT/static/s/zh-CN.js"
        if [ -d "/opt/ilbot-locales/$locale/static" ]; then
            cp -a "/opt/ilbot-locales/$locale/static/." "$ILBOT_ROOT/static/"
        fi
        printf '%s\n' "$locale" > "$marker"
    fi

    printf '==> Initialization finished\n'
}

run_logger() {
    require_initialized
    local name
    for name in IRC_SERVER IRC_NICK IRC_CHANNELS; do
        require_env "$name"
    done

    local port=${IRC_PORT:-6667}
    local ssl=${IRC_SSL:-0}
    local password=${IRC_PASSWORD:-}
    for name in IRC_PORT IRC_SSL IRC_PASSWORD; do
        reject_newlines "$name" "${!name-}"
    done

    [[ "$IRC_SERVER" =~ ^[^[:space:]]+$ ]] \
        || error "IRC_SERVER must not contain whitespace"
    [[ "$IRC_NICK" =~ ^[^[:space:]]+$ ]] \
        || error "IRC_NICK must not contain whitespace"
    [[ "$port" =~ ^[0-9]+$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) \
        || error "IRC_PORT must be an integer from 1 to 65535"
    [[ "$ssl" =~ ^[01]$ ]] \
        || error "IRC_SSL must be 0 or 1"
    validate_channels "$IRC_CHANNELS"

    local server_escaped nick_escaped password_escaped channels_escaped
    server_escaped=$(escape_config_value "$IRC_SERVER")
    nick_escaped=$(escape_config_value "$IRC_NICK")
    password_escaped=$(escape_config_value "$password")
    channels_escaped=$(escape_config_value "$IRC_CHANNELS")

    cat > "$BOT_CONFIG" <<EOF
server = $server_escaped
port = $port
ssl = $ssl
password = $password_escaped
nick = $nick_escaped
channel = $channels_escaped
EOF

    exec perl "$ILBOT_ROOT/bin/ilbot2.pl" "$BOT_CONFIG"
}

run_web() {
    require_initialized
    local workers=${ILBOT_WEB_WORKERS:-2}
    reject_newlines ILBOT_WEB_WORKERS "${ILBOT_WEB_WORKERS-}"
    [[ "$workers" =~ ^[1-9][0-9]*$ ]] \
        || error "ILBOT_WEB_WORKERS must be a positive integer"
    exec starman --workers "$workers" --listen 0.0.0.0:5000 \
        "$ILBOT_ROOT/www/ilbot.psgi"
}

run_maintain() {
    require_initialized
    local name
    for name in DB_HOST DB_NAME DB_USER DB_PASSWORD; do
        require_env "$name"
    done

    MYSQL_PWD="$DB_PASSWORD" mysql \
        --host="$DB_HOST" \
        --port=3306 \
        --user="$DB_USER" \
        "$DB_NAME" < "$ILBOT_ROOT/sql/update-cache.mysql"

    "$ILBOT_ROOT/bin/create-search-index" --verbose

    local span
    span=$(MYSQL_PWD="$DB_PASSWORD" mysql \
        --batch \
        --skip-column-names \
        --host="$DB_HOST" \
        --port=3306 \
        --user="$DB_USER" \
        "$DB_NAME" \
        --execute='SELECT COALESCE(DATEDIFF(MAX(day), MIN(day)), 0) FROM ilbot_day')
    [[ "$span" =~ ^[0-9]+$ ]] || error "database returned an invalid activity span: $span"

    if ((span >= 2)); then
        local steps=$span
        ((steps <= 100)) || steps=100
        (
            cd "$ILBOT_ROOT/bin"
            perl ./cron-graphs.pl --steps="$steps"
        )
    else
        printf '==> Skipping activity graphs: log history spans %s day(s)\n' "$span"
    fi
}

run_maintenance_loop() {
    local interval=${ILBOT_MAINTENANCE_INTERVAL_SECONDS:-3600}
    reject_newlines ILBOT_MAINTENANCE_INTERVAL_SECONDS \
        "${ILBOT_MAINTENANCE_INTERVAL_SECONDS-}"
    [[ "$interval" =~ ^[1-9][0-9]*$ ]] \
        || error "ILBOT_MAINTENANCE_INTERVAL_SECONDS must be a positive integer"

    local stopping=0
    local sleep_pid=''
    stop_maintenance() {
        stopping=1
        if [ -n "$sleep_pid" ]; then
            kill "$sleep_pid" 2>/dev/null || true
        fi
    }
    trap stop_maintenance TERM INT

    while ((stopping == 0)); do
        if ! /entrypoint.sh maintain; then
            printf 'ERROR: maintenance iteration failed; retrying in %s seconds\n' \
                "$interval" >&2
        fi
        ((stopping == 0)) || break
        sleep "$interval" &
        sleep_pid=$!
        wait "$sleep_pid" || true
        sleep_pid=''
    done
}

case "${1:-}" in
    init) initialize ;;
    logger) run_logger ;;
    web) run_web ;;
    maintain) run_maintain ;;
    maintenance) run_maintenance_loop ;;
    *) exec "$@" ;;
esac

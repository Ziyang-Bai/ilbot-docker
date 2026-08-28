FROM perl:5.40-bookworm

ARG ILBOT_REVISION=6e221ab6add35c57f2757479bd035c1a8f8a1e10


RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        default-libmysqlclient-dev \
        default-mysql-client \
        gnuplot-nox \
        libssl-dev \
        zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/ilbot

RUN curl -fsSL "https://github.com/moritz/ilbot/archive/${ILBOT_REVISION}.tar.gz" \
    | tar -xz --strip-components=1

RUN cpanm --notest --configure-timeout 600 DBD::mysql@4.055
RUN cpanm --notest --configure-timeout 600 --installdeps .
RUN cpanm --notest --configure-timeout 600 Starman IO::Socket::SSL POE::Component::SSLify
ARG ILBOT_LOCALE=en
RUN set -eux; \
    case "$ILBOT_LOCALE" in \
        en|fr|zh-CN) ;; \
        *) echo "Unsupported ILBOT_LOCALE: $ILBOT_LOCALE (expected en, fr, or zh-CN)" >&2; exit 1 ;; \
    esac


RUN set -eux; \
    mkdir -p /opt/ilbot-locales/en/template /opt/ilbot-locales/fr/template; \
    for template in channel-index day footer index line linkblock search spam; do \
        cp "config/template/${template}.tmpl" "/opt/ilbot-locales/en/template/${template}.tmpl"; \
        cp "config/template/${template}.tmpl" "/opt/ilbot-locales/fr/template/${template}.tmpl"; \
        if [ -f "config/template/${template}.fr.tmpl" ]; then \
            cp "config/template/${template}.fr.tmpl" "/opt/ilbot-locales/fr/template/${template}.tmpl"; \
        fi; \
    done

COPY locales/zh-CN/ /opt/ilbot-locales/zh-CN/

RUN set -eux; \
    printf '%s\n' "$ILBOT_LOCALE" > /opt/ilbot-locale; \
    case "$ILBOT_LOCALE" in \
        fr) printf '%s\n' fr > /opt/ilbot-language ;; \
        en|zh-CN) printf '%s\n' en > /opt/ilbot-language ;; \
    esac; \
    useradd --uid 10001 --create-home --shell /usr/sbin/nologin ilbot; \
    mkdir -p /data /tmp/ilbot; \
    chown ilbot:ilbot /data /tmp/ilbot

COPY --chown=root:root entrypoint.sh /entrypoint.sh
RUN chmod 0755 /entrypoint.sh

ENV TMPDIR=/tmp/ilbot
USER ilbot
WORKDIR /usr/src/ilbot
ENTRYPOINT ["/entrypoint.sh"]

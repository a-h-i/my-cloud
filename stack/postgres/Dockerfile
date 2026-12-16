FROM postgres:18.4-trixie@sha256:a02db8cac496f15b094798a38254f14d6e00741f709360e5e00bb6668ea31636

# renovate: datasource=deb depName=barman-cli-cloud registryUrl=https://apt.postgresql.org/pub/repos/apt?suite=trixie-pgdg&components=main&binaryArch=amd64
ARG BARMAN_VERSION=3.21.0-1.pgdg13+1

# hadolint ignore=DL3008
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    "barman-cli-cloud=$BARMAN_VERSION" "python3-barman=$BARMAN_VERSION" ca-certificates python3-zstandard \
  && rm -rf /var/lib/apt/lists/*

# Barman's workaround for S3-compatible stores that reject boto3's newer checksum headers.
ENV AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required

COPY bin/ /usr/local/bin/
COPY postgresql.conf /etc/postgresql/postgresql.conf

CMD ["postgres", "-c", "config_file=/etc/postgresql/postgresql.conf"]

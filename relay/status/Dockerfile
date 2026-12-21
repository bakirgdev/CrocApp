# The `status` service in ../compose.yml: status-sync.sh and the tools it calls.
FROM alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN apk add --no-cache bind-tools curl jq nftables
COPY status-sync.sh /status-sync.sh
CMD ["sh", "/status-sync.sh"]

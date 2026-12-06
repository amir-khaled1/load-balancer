# Client de test sur le segment des répartiteurs : sonde vers la VIP et capture tcpdump
FROM alpine:3.22

# coreutils : date +%s.%3N (le date de busybox n'a pas les millisecondes)
RUN apk add --no-cache bash curl coreutils tcpdump

COPY probe.sh analyze.sh /usr/local/bin/
RUN sed -i 's/\r$//' /usr/local/bin/*.sh && chmod 0755 /usr/local/bin/*.sh

WORKDIR /captures
CMD ["sleep", "infinity"]

FROM postgres:16
COPY db/ /opt/equipcare/db/
COPY --chmod=755 docker/equipcare-db.sh /usr/local/bin/equipcare-db
COPY --chmod=755 docker/10-init.sh /docker-entrypoint-initdb.d/10-init.sh

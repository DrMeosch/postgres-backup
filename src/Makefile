.PHONY: list restore restore-pitr

list:
	runuser -u postgres -- env PGPASSWORD="$(PGPASSWORD)" \
	  pgbackrest --stanza=main info

restore:
	RESTORE_SET="$(RESTORE_SET)" \
	RESTORE_DB_EXCLUDE="$(RESTORE_DB_EXCLUDE)" \
	  /usr/local/bin/restore-test.sh immediate

restore-pitr:
	@test -n "$(PITR_TARGET)" || (echo 'Set PITR_TARGET' >&2; exit 2)
	PITR_TARGET="$(PITR_TARGET)" \
	RESTORE_SET="$(RESTORE_SET)" \
	RESTORE_DB_EXCLUDE="$(RESTORE_DB_EXCLUDE)" \
	  /usr/local/bin/restore-test.sh pitr

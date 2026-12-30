-- Blueprint §5.1: a second OWNER is a verified, consenting independent account,
-- not a Staff permission grant. This private auth-side table is not a new
-- restaurant role or public domain table. Only fixed functions are exposed.
CREATE TABLE pos_private.owner_invitations (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL,
    store_id uuid NOT NULL,
    issuer_membership_id uuid NOT NULL,
    issuer_user_id uuid NOT NULL REFERENCES pos.users(id) ON DELETE RESTRICT,
    recipient_email text NOT NULL CHECK (char_length(recipient_email) BETWEEN 3 AND 254
        AND recipient_email=lower(btrim(recipient_email))),
    token_hash bytea UNIQUE NOT NULL CHECK (octet_length(token_hash)=32),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    consumed_at timestamptz,
    accepted_member_id uuid,
    FOREIGN KEY (tenant_id,store_id) REFERENCES pos.stores(tenant_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,issuer_membership_id) REFERENCES pos.memberships(tenant_id,id) ON DELETE RESTRICT,
    FOREIGN KEY (tenant_id,accepted_member_id) REFERENCES pos.memberships(tenant_id,id) ON DELETE RESTRICT,
    CHECK ((consumed_at IS NULL)=(accepted_member_id IS NULL)),
    CHECK (consumed_at IS NULL OR revoked_at IS NULL)
);
CREATE INDEX owner_invite_issuer ON pos_private.owner_invitations(tenant_id,store_id,issuer_membership_id,expires_at);
CREATE INDEX owner_invite_recipient ON pos_private.owner_invitations(tenant_id,store_id,recipient_email);
REVOKE ALL ON TABLE pos_private.owner_invitations FROM PUBLIC;

CREATE FUNCTION pos_private.owner_invitation_actor()
RETURNS TABLE(user_id uuid,tenant_id uuid,store_id uuid,membership_id uuid,normalized_email text)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
  SELECT w.user_id,s.tenant_id,s.store_id,s.membership_id,u.normalized_email
  FROM pos_private.owner_device_request_scope() s
  JOIN pos_private.owner_web_sessions w ON w.token_hash=CASE
    WHEN current_setting('app.owner_session_digest',true) ~ '^[0-9a-f]{64}$'
    THEN decode(current_setting('app.owner_session_digest',true),'hex') END
  JOIN pos.users u ON u.id=w.user_id AND u.status='ACTIVE'
  JOIN pos_private.verified_owner_emails v ON v.user_id=u.id AND lower(v.delivery_email)=u.normalized_email
  WHERE s.recent_mfa
$$;
REVOKE ALL ON FUNCTION pos_private.owner_invitation_actor() FROM PUBLIC;

CREATE POLICY owner_invitation_issue_audit ON pos.audit_events FOR INSERT TO pos_migrator WITH CHECK (
  action IN ('OWNER_INVITATION_ISSUED','OWNER_INVITATION_REVOKED') AND target_type='OWNER_INVITATION'
  AND EXISTS (SELECT 1 FROM pos_private.owner_invitation_actor() a
     WHERE (a.tenant_id,a.store_id,a.membership_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.actor_id))
);

CREATE FUNCTION pos_private.issue_owner_invitation(invite_id uuid, target_email text, digest bytea, request_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM pos_private.owner_invitation_actor();
  IF NOT FOUND THEN RAISE EXCEPTION 'Verified recent Owner required' USING ERRCODE='42501'; END IF;
  IF invite_id IS NULL OR digest IS NULL OR octet_length(digest)<>32
     OR target_email IS NULL OR char_length(target_email) NOT BETWEEN 3 AND 254
     OR target_email<>lower(btrim(target_email)) OR target_email ~ '[[:cntrl:]]'
     OR target_email=a.normalized_email
  THEN RAISE EXCEPTION 'Invalid invitation target' USING ERRCODE='22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(a.tenant_id::text||':'||a.membership_id::text,202612310034));
  PERFORM pg_advisory_xact_lock(hashtextextended(a.tenant_id::text||':'||a.store_id::text||':'||target_email,202612310035));
  IF (SELECT count(*) FROM pos_private.owner_invitations
      WHERE (tenant_id,issuer_membership_id)=(a.tenant_id,a.membership_id)
       AND created_at>clock_timestamp()-interval '15 minutes')>=10
  THEN RAISE EXCEPTION 'Invitation rate limit' USING ERRCODE='55000'; END IF;
  UPDATE pos_private.owner_invitations SET revoked_at=clock_timestamp()
    WHERE (tenant_id,store_id,recipient_email)=(a.tenant_id,a.store_id,target_email)
      AND consumed_at IS NULL AND revoked_at IS NULL;
  INSERT INTO pos_private.owner_invitations(id,tenant_id,store_id,issuer_membership_id,issuer_user_id,recipient_email,token_hash,expires_at)
    VALUES(invite_id,a.tenant_id,a.store_id,a.membership_id,a.user_id,target_email,digest,clock_timestamp()+interval '15 minutes');
  INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id)
    VALUES(a.tenant_id,gen_random_uuid(),a.store_id,a.membership_id,'OWNER_INVITATION_ISSUED','OWNER_INVITATION',invite_id,request_id);
END $$;
REVOKE ALL ON FUNCTION pos_private.issue_owner_invitation(uuid,text,bytea,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.issue_owner_invitation(uuid,text,bytea,uuid) TO pos_owner_auth;

CREATE FUNCTION pos_private.owner_invitation_accept_scope()
RETURNS TABLE(invite_id uuid,tenant_id uuid,store_id uuid,recipient_user uuid,issuer_member uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
  SELECT i.id,i.tenant_id,i.store_id,a.user_id,i.issuer_membership_id
  FROM pos_private.owner_invitation_actor() a
  JOIN pos_private.owner_invitations i ON i.recipient_email=a.normalized_email
  JOIN LATERAL pos_private.owner_store_scope(i.issuer_user_id,i.tenant_id,i.store_id) issuer
    ON issuer.membership_id=i.issuer_membership_id
  WHERE i.token_hash=CASE WHEN current_setting('app.owner_invitation_digest',true) ~ '^[0-9a-f]{64}$'
    THEN decode(current_setting('app.owner_invitation_digest',true),'hex') END
    AND i.expires_at>statement_timestamp() AND i.revoked_at IS NULL AND i.consumed_at IS NULL
    AND a.user_id<>i.issuer_user_id
$$;
REVOKE ALL ON FUNCTION pos_private.owner_invitation_accept_scope() FROM PUBLIC;

-- Policies for fixed migration-owned operation only; owner-auth receives
-- neither arbitrary membership INSERT nor global user/credential privileges.
CREATE POLICY owner_invitation_issuer_lock_read ON pos.memberships FOR SELECT TO pos_migrator USING (
    role='OWNER' AND status='ACTIVE' AND EXISTS (
      SELECT 1 FROM pos_private.owner_invitation_accept_scope() s
      WHERE (s.tenant_id,s.issuer_member)=(memberships.tenant_id,memberships.id))
);
CREATE POLICY owner_invitation_issuer_lock_update ON pos.memberships FOR UPDATE TO pos_migrator USING (
    role='OWNER' AND status='ACTIVE' AND EXISTS (
      SELECT 1 FROM pos_private.owner_invitation_accept_scope() s
      WHERE (s.tenant_id,s.issuer_member)=(memberships.tenant_id,memberships.id))
) WITH CHECK (false);
CREATE POLICY owner_invitation_member_insert ON pos.memberships FOR INSERT TO pos_migrator WITH CHECK (
    role='OWNER' AND status='ACTIVE' AND id::text=current_setting('app.owner_invited_membership',true)
    AND EXISTS (SELECT 1 FROM pos_private.owner_invitation_accept_scope() s
      WHERE (s.tenant_id,s.recipient_user)=(memberships.tenant_id,memberships.user_id))
);
CREATE POLICY owner_invitation_assignment_insert ON pos.store_memberships FOR INSERT TO pos_migrator WITH CHECK (
    membership_id::text=current_setting('app.owner_invited_membership',true)
    AND EXISTS (SELECT 1 FROM pos_private.owner_invitation_accept_scope() s
      WHERE (s.tenant_id,s.store_id)=(store_memberships.tenant_id,store_memberships.store_id))
);
CREATE POLICY owner_invitation_accept_audit ON pos.audit_events FOR INSERT TO pos_migrator WITH CHECK (
    action='OWNER_INVITATION_ACCEPTED' AND target_type='OWNER_INVITATION'
    AND actor_id::text=current_setting('app.owner_invited_membership',true)
    AND EXISTS (SELECT 1 FROM pos_private.owner_invitation_accept_scope() s
      WHERE (s.tenant_id,s.store_id,s.invite_id)=(audit_events.tenant_id,audit_events.store_id,audit_events.target_id))
);

CREATE FUNCTION pos_private.accept_owner_invitation(digest bytea, member_name text, request_id uuid)
RETURNS TABLE(tenant_id uuid,store_id uuid,membership_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE i record; s record; new_member uuid;
BEGIN
  IF digest IS NULL OR octet_length(digest)<>32 OR member_name IS NULL
       OR char_length(btrim(member_name)) NOT BETWEEN 1 AND 120 OR member_name ~ '[[:cntrl:]]'
  THEN RAISE EXCEPTION 'Invalid invitation input' USING ERRCODE='22023'; END IF;
  PERFORM set_config('app.owner_invitation_digest',encode(digest,'hex'),true);
  SELECT * INTO s FROM pos_private.owner_invitation_accept_scope();
  IF NOT FOUND THEN RAISE EXCEPTION 'Invitation unavailable' USING ERRCODE='42501'; END IF;
  SELECT * INTO i FROM pos_private.owner_invitations WHERE id=s.invite_id FOR UPDATE;
  IF NOT FOUND OR i.revoked_at IS NOT NULL OR i.consumed_at IS NOT NULL OR i.expires_at<=clock_timestamp()
  THEN RAISE EXCEPTION 'Invitation unavailable' USING ERRCODE='42501'; END IF;
  -- Lock the issuer's active Owner membership; a concurrent disable cannot
  -- race past acceptance. The same scope is checked again before committing.
  PERFORM 1 FROM pos.memberships m WHERE (m.tenant_id,m.id)=(s.tenant_id,s.issuer_member)
      AND m.role='OWNER' AND m.status='ACTIVE' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invitation unavailable' USING ERRCODE='42501'; END IF;
  new_member:=gen_random_uuid();
  PERFORM set_config('app.owner_invited_membership',new_member::text,true);
  INSERT INTO pos.memberships(tenant_id,id,user_id,role,display_name,status)
     VALUES(s.tenant_id,new_member,s.recipient_user,'OWNER',btrim(member_name),'ACTIVE');
  INSERT INTO pos.store_memberships(tenant_id,store_id,membership_id)
     VALUES(s.tenant_id,s.store_id,new_member);
  INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id)
     VALUES(s.tenant_id,gen_random_uuid(),s.store_id,new_member,'OWNER_INVITATION_ACCEPTED','OWNER_INVITATION',s.invite_id,request_id);
  IF i.expires_at<=clock_timestamp() OR NOT EXISTS (SELECT 1 FROM pos_private.owner_invitation_accept_scope())
  THEN RAISE EXCEPTION 'Invitation unavailable' USING ERRCODE='42501'; END IF;
  UPDATE pos_private.owner_invitations SET consumed_at=clock_timestamp(),accepted_member_id=new_member WHERE id=i.id;
  RETURN QUERY SELECT s.tenant_id,s.store_id,new_member;
END $$;
REVOKE ALL ON FUNCTION pos_private.accept_owner_invitation(bytea,text,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.accept_owner_invitation(bytea,text,uuid) TO pos_owner_auth;

CREATE FUNCTION pos_private.revoke_owner_invitation(invite_id uuid, request_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a record; i record;
BEGIN
  SELECT * INTO a FROM pos_private.owner_invitation_actor();
  IF NOT FOUND THEN RAISE EXCEPTION 'Verified recent Owner required' USING ERRCODE='42501'; END IF;
  SELECT * INTO i FROM pos_private.owner_invitations
    WHERE (tenant_id,store_id,id)=(a.tenant_id,a.store_id,invite_id) FOR UPDATE;
  IF NOT FOUND OR i.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Invitation unavailable' USING ERRCODE='42501';
  END IF;
  IF i.revoked_at IS NOT NULL THEN RETURN; END IF;
  UPDATE pos_private.owner_invitations SET revoked_at=clock_timestamp() WHERE id=invite_id;
  INSERT INTO pos.audit_events(tenant_id,id,store_id,actor_id,action,target_type,target_id,request_id)
    VALUES(a.tenant_id,gen_random_uuid(),a.store_id,a.membership_id,'OWNER_INVITATION_REVOKED','OWNER_INVITATION',invite_id,request_id);
END $$;
REVOKE ALL ON FUNCTION pos_private.revoke_owner_invitation(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pos_private.revoke_owner_invitation(uuid,uuid) TO pos_owner_auth;

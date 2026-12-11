-- Report a valid but protected VPS identity separately from a malformed account number.
-- Preserve the broker, membership, capacity, encryption and duplicate-EA guards verbatim.
do $$declare definition text;patched text;begin
 select pg_get_functiondef('public.reserve_galaxy_lab(uuid,text,text,text,text,text,text,text)'::regprocedure) into definition;
 if position('OWNER_ACCOUNT_PROTECTED' in definition)=0 then
  patched:=replace(definition,
   $old$if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' or exists(select 1 from galaxy_labs_protected_accounts where login=p_login) then raise exception 'INVALID_LOGIN';end if;$old$,
   $new$if p_login is null or p_login !~ '^[1-9][0-9]{0,17}$' then raise exception 'INVALID_LOGIN';end if;
 if exists(select 1 from galaxy_labs_protected_accounts where login=p_login) then raise exception 'OWNER_ACCOUNT_PROTECTED';end if;$new$);
  if patched=definition then raise exception 'PROTECTED_ACCOUNT_GUARD_NOT_FOUND';end if;
  execute patched;
 end if;
end;$$;
notify pgrst,'reload schema';

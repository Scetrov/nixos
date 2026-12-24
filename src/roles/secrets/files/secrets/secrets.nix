let
  root = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ4+AJpii7j0hNxwfVPnW+LVXBrp41GLZ4qjBZtC50mb";
  scetrov_hsm = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDB7n7NyXkm6OucNqS9ExJPUJk/+jhcIxTJD3RnEt2IywDvHWUOBBEcfpOxprj54UsJDrfAslIvhFZkjEi+3Tgow1qC7+HVS3GfNu1YCP+MmTOnnEXgAhtaM7LTVFgt9QYEZeSpgrIIaKSlb515ln4Ghy+Jehbs06V6TcJYG/qIQd1RXN40O13VEyXmNAVRSf9ra7Emfg1OLzu7wabhxLqeLGBJ2cf0QKf0+ip+jYqbq/D2ZsCBYmGgQcKiopuCW7a51zzu/Df6G+SJS2yzWwZx1PjJ0yqUFWpuVDlRJi2sBbBTL1TUftMzRiZsyQPrS/eAlGLxzGjmvjzZ3pLZtD5xc6Qs7By/r/5Acxbp+2wn3fuo6lVmD5P54R0PsQyw7jrV7C7Zb7Cl7EuXZqW3Pm42aowq4skstTmdXsZZx0RkFvFaxDw5IFtC78E5Dwy/4pECLNXQ8stc6A5MKElGwHhcABK8IdUGf6R0lU4yEzknb7KhvERZRKEslQh3Jcn+7zScc5WBbjT3SMEdySWPMwreOpe1gnt+6MSf/8lpQCyBOP1Mr4/SSa95pJpWyRr1OSPi0KgOvSTVwppG6thcV1fRpGsDtpPB192KKrzInP3fxF0UOT3PhLgn7zZAlyGBAIel4m/zK0tqjL3kG2CNwnOkMrq5CTdK1JS7KnK4a/rxCw==";
  scetrov_bastion = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDwzBwHyUdD/SVJygUmn+Dr8zwEttHMDxULn7f8CJQhnBaBZROAwuhIDCbgVKqwFqDbDI1domlGwMXUUSB1OGdCEXCE/YOtnYidvxhGIjR7uDgIwnMBL+eqzfH2OGKJf+qxsdLPg5ujhCUD0tAxP6Q0C9ur0o/cjE3228vU0VVOYpnKVpJevrDbi0ZIQf6cAxntKGkJgSFaMw5zdxeVWhOutK/dkr9SY6zjJs3aOPDo/FykWd5vDbfkHpQv0R3eB5fYiJJAxmlSL32YjdNc5aHRqcpJ/AxpX5fxMaKp9EnpnLBEQpl15A5iXlAxYLYeWb0EKJmLFwdvvsT4ux7MUKry5OLzyG/2ySqn12gM/mCze6hb6RWDcxDbHJmyvnopRAwVoKmVMhKf8tsDhWruH8d7MaOya1wwi93VDdG3KKJGwQX53GFnWch68k7aplglUt1sQKmjrCkXR8o2l/lftr/3xi0fF5nqakYYoyqA9IhlHe9PdJxnjOr54FCcgH21Mtc2CTY17mgWD45KyfvIyKOzyU8Hb4JlY3L1VXgjmLEBDpOB/jXxmV/8UUisupzyaveck0ypj4MX7IsPwny5XZc/PXuWFuVV2gYvDcBNAde/jyW16rrzYI2xGbDzc9OCa0gUES68G0Xs37py7Bk0SC13dWX6akI7bPnKunIn4ZHicQ==";
  users = [
    root
    scetrov_hsm
    scetrov_bastion
  ];

  devenv = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID/F3dBtSPoouR5qVTHCJTsVVgPBFTFJB1WVxnUkvgKa";
  habiki = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ6Gw0SitGQ9Z2WcxD/KyS142YlBZYg6aFeYymRIdMFR";
  fyne = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINvBuSO0VPVxwSjlOZKssPx9VMULX1jC+4c/vfY78Bkp";
  systems = [
    devenv
    habiki
    fyne
  ];
in
{
  "authentik_admin_user.age".publicKeys = users ++ systems;
  "authentik_bootstrap_password.age".publicKeys = users ++ systems;
  "authentik_bootstrap_email.age".publicKeys = users ++ systems;
  "authentik_bootstrap_token.age".publicKeys = users ++ systems;
  "authentik_api_token.age".publicKeys = users ++ systems;
  "authentik_admin_password.age".publicKeys = users ++ systems;
  "user_password_hashed.age".publicKeys = users ++ systems;
  "ssh_hsm_key.age".publicKeys = users ++ systems;
  "ssh_bastion_key.age".publicKeys = users ++ systems;
  "wireless_pskraw.age".publicKeys = users ++ systems;
  "wireless_ssid.age".publicKeys = users ++ systems;
  # devenv is Bullit\'s host key; do not distribute the XRDP CA to other hosts.
  "xrdp_ca_cert.age".publicKeys = users ++ [ devenv ];
  "xrdp_ca_key.age".publicKeys = users ++ [ devenv ];
  "xrdp_crl_publisher_key.age".publicKeys = users ++ [ devenv ];
  "authentik_postgresql_password.age".publicKeys = users ++ systems;
  "authentik_secret_key.age".publicKeys = users ++ systems;
  "cloudflare_dns_zone_api_key.age".publicKeys = users ++ systems;
  "cloudflare_headscale_ddns_api_token.age".publicKeys = users ++ systems;
  "cloudflare_email.age".publicKeys = users ++ systems;
  "grafana_authentik_client_id.age".publicKeys = users ++ systems;
  "grafana_authentik_client_secret.age".publicKeys = users ++ systems;
  "grafana_secret_key.age".publicKeys = users ++ systems;
  "grafana_renderer_environment.age".publicKeys = users ++ systems;
  "syncthing_gui_password.age".publicKeys = users ++ systems;
  "hermes_webui_env.age".publicKeys = users ++ systems;
  "home_assistant_metrics_token.age".publicKeys = users ++ systems;
  "oncall_secret_key.age".publicKeys = users ++ systems;
  "oncall_postgresql_password.age".publicKeys = users ++ systems;
  "grafana_oncall_api_key.age".publicKeys = users ++ systems;
  "loki_token.age".publicKeys = users ++ systems;
  "loki_token_hash.age".publicKeys = users ++ systems;
  "mimir_write_token.age".publicKeys = users ++ systems;
  "mimir_write_token_hash.age".publicKeys = users ++ systems;
  "dtrack_db_password.age".publicKeys = users ++ systems;
  "dtrack_github_pat.age".publicKeys = users ++ systems;
  "github_sbom_collector_private_key.age".publicKeys = users ++ [ habiki ];
  "reapers_arsenal_sync_source_app_key.age".publicKeys = users ++ [ habiki ];
  "reapers_arsenal_sync_destination_app_key.age".publicKeys = users ++ [ habiki ];
  "sui_maintenance_gpg_signing_key.age".publicKeys = users ++ [ habiki ];
  "sui_maintenance_github_app_private_key.age".publicKeys = users ++ [ habiki ];
  "dtrack_sbom_collector_token.age".publicKeys = users ++ [ habiki ];
  "dtrack_nvd_api_key.age".publicKeys = users ++ systems;
  "dtrack_oidc_client_id.age".publicKeys = users ++ systems;
  "dtrack_oidc_client_secret.age".publicKeys = users ++ systems;
  "forgejo_oidc_client_id.age".publicKeys = users ++ systems;
  "forgejo_oidc_client_secret.age".publicKeys = users ++ systems;
  "forgejo_metrics_token.age".publicKeys = users ++ systems;
  "forgejo_mirrors_token.age".publicKeys = users ++ [ habiki ];
  "forgejo_mirrors_github_token.age".publicKeys = users ++ [ habiki ];
  "miniflux_subscription_api_token.age".publicKeys = users ++ [ habiki ];
  "tinysurge_discord_env.age".publicKeys = users ++ [ habiki ];
  "miniflux_db_password.age".publicKeys = users ++ [ habiki ];
  "miniflux_database_url.age".publicKeys = users ++ [ habiki ];
  "miniflux_oidc_client_id.age".publicKeys = users ++ [ habiki ];
  "miniflux_oidc_client_secret.age".publicKeys = users ++ [ habiki ];
  "headscale_oidc_client_secret.age".publicKeys = users ++ [ habiki ];
  "headplane_oidc_client_secret.age".publicKeys = users ++ [ habiki ];
  "headplane_cookie_secret.age".publicKeys = users ++ [ habiki ];
  "filebrowser_oidc_client_id.age".publicKeys = users ++ [ habiki ];
  "filebrowser_oidc_client_secret.age".publicKeys = users ++ [ habiki ];
  "filebrowser_reconciler_client_id.age".publicKeys = users ++ [ habiki ];
  "filebrowser_reconciler_app_password.age".publicKeys = users ++ [ habiki ];
  "filebrowser_reconciler_public_key.age".publicKeys = users ++ [ habiki ];
  "immich_oidc_client_id.age".publicKeys = users ++ [ habiki ];
  "immich_oidc_client_secret.age".publicKeys = users ++ [ habiki ];
  "immich_admin_email.age".publicKeys = users ++ [ habiki ];
  "immich_admin_password.age".publicKeys = users ++ [ habiki ];
  "penpot_db_password.age".publicKeys = users ++ [ habiki ];
  "penpot_secret_key.age".publicKeys = users ++ [ habiki ];
  "penpot_oidc_client_id.age".publicKeys = users ++ [ habiki ];
  "penpot_oidc_client_secret.age".publicKeys = users ++ [ habiki ];
  "mcp_client_token.age".publicKeys = users ++ systems;
  "garage_rpc_secret.age".publicKeys = users ++ systems;
  "garage_admin_token.age".publicKeys = users ++ systems;
  "garage_admin_environment.age".publicKeys = users ++ systems;
  "garage_metrics_token.age".publicKeys = users ++ systems;
  "garage_metrics_environment.age".publicKeys = users ++ systems;
  "garage_admin_automation_token.age".publicKeys = users ++ systems;
  "grafana_mcp_token.age".publicKeys = users ++ systems;
  "github_repository_observability_app_id.age".publicKeys = users ++ systems;
  "github_repository_observability_private_key.age".publicKeys = users ++ systems;
  "openrouter_management_env.age".publicKeys = users ++ systems;
  "chatgpt_account_id.age".publicKeys = users ++ systems;
  "project_zomboid_admin_password.age".publicKeys = users ++ systems;
  "project_zomboid_join_password.age".publicKeys = users ++ systems;
}

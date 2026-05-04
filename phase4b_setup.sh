#!/usr/bin/env bash
# ============================================================
# Phase 4B — Remaining service roles
# Roles: dns, proxy, radius, intranet, web_public
# ============================================================
set -euo pipefail

if [[ ! -f "README.md" ]] || [[ ! -d "branches" ]] || [[ ! -d "ansible-deployment/roles/fileserver" ]]; then
  echo "ERROR: Run from cisco-branch-iac-demo project root (Phase 4A must be done)."
  exit 1
fi

PROJECT_ROOT="$(pwd)"
ANSIBLE_DIR="${PROJECT_ROOT}/ansible-deployment"

# ============================================================
# Create role directories
# ============================================================
echo "==> Creating role directories"
for role in dns proxy radius intranet web_public; do
  mkdir -p "ansible-deployment/roles/${role}"/{tasks,handlers,templates,defaults,vars,meta,files}
done

# ============================================================
# ROLE: dns (Pi-hole in Docker)
# ============================================================
echo "==> Writing roles/dns"

cat > ansible-deployment/roles/dns/meta/main.yml <<'EOF'
galaxy_info:
  author: Cisco Branch IaC Demo
  description: Pi-hole v6 DNS server in Docker (HA node)
  license: MIT
  min_ansible_version: "2.17"
dependencies:
  - role: common
EOF

cat > ansible-deployment/roles/dns/defaults/main.yml <<'EOF'
---
# Pi-hole configuration
dns_pihole_image: "pihole/pihole:2024.07.0"
dns_pihole_data_dir: "/opt/pihole"
dns_pihole_timezone: "{{ branch.metadata.timezone | default('Europe/Rome') }}"
dns_pihole_web_password: "{{ lookup('env', 'DNS_PIHOLE_PASSWORD') | default('PiholeAdmin!', true) }}"

# Upstream resolvers (used when Pi-hole forwards queries)
dns_upstream_servers:
  - "1.1.1.1"
  - "9.9.9.9"

# Docker packages
dns_docker_packages:
  - docker.io
  - docker-compose-v2

# Custom DNS records — computed from branch YAML
# These will be generated in tasks/main.yml based on the proxy IP,
# so *.bitpath.it resolves to the proxy which then routes to services.
EOF

cat > ansible-deployment/roles/dns/handlers/main.yml <<'EOF'
---
- name: restart pihole
  ansible.builtin.shell: "docker compose -f {{ dns_pihole_data_dir }}/docker-compose.yml restart"
  become: true
EOF

cat > ansible-deployment/roles/dns/tasks/main.yml <<'EOF'
---
- name: "Install Docker"
  ansible.builtin.apt:
    name: "{{ dns_docker_packages }}"
    state: present
  become: true

- name: "Ensure Docker is running"
  ansible.builtin.systemd:
    name: docker
    enabled: true
    state: started
  become: true

- name: "Disable systemd-resolved (Pi-hole needs port 53)"
  ansible.builtin.systemd:
    name: systemd-resolved
    enabled: false
    state: stopped
  become: true
  failed_when: false

- name: "Replace /etc/resolv.conf to avoid resolved loop"
  ansible.builtin.copy:
    content: |
      nameserver {{ dns_upstream_servers[0] }}
      nameserver {{ dns_upstream_servers[1] }}
    dest: /etc/resolv.conf
    owner: root
    group: root
    mode: "0644"
    force: true
  become: true

- name: "Create Pi-hole data directory"
  ansible.builtin.file:
    path: "{{ dns_pihole_data_dir }}"
    state: directory
    mode: "0755"
  become: true

- name: "Compute custom DNS records from branch config"
  ansible.builtin.set_fact:
    dns_custom_records:
      - { host: "intranet.{{ branch.public_exposure.public_hostname | regex_replace('^www\\.', '') }}", ip: "{{ branch.services.proxy.ip }}" }
      - { host: "files.{{ branch.public_exposure.public_hostname | regex_replace('^www\\.', '') }}", ip: "{{ branch.services.proxy.ip }}" }
      - { host: "proxy.{{ branch.public_exposure.public_hostname | regex_replace('^www\\.', '') }}", ip: "{{ branch.services.proxy.ip }}" }
      - { host: "{{ branch.public_exposure.public_hostname }}", ip: "{{ branch.services.proxy.ip }}" }

- name: "Deploy docker-compose.yml for Pi-hole"
  ansible.builtin.template:
    src: docker-compose.yml.j2
    dest: "{{ dns_pihole_data_dir }}/docker-compose.yml"
    mode: "0644"
  become: true
  notify: restart pihole

- name: "Start Pi-hole container"
  ansible.builtin.shell: "docker compose -f {{ dns_pihole_data_dir }}/docker-compose.yml up -d"
  become: true
  args:
    chdir: "{{ dns_pihole_data_dir }}"

- name: "Wait for Pi-hole DNS to respond"
  ansible.builtin.wait_for:
    host: "127.0.0.1"
    port: 53
    delay: 5
    timeout: 60
  failed_when: false
EOF

cat > ansible-deployment/roles/dns/templates/docker-compose.yml.j2 <<'EOF'
# {{ ansible_managed }}
# Branch: {{ branch.metadata.display_name }}
services:
  pihole:
    container_name: pihole
    image: {{ dns_pihole_image }}
    restart: unless-stopped
    network_mode: "host"
    environment:
      TZ: "{{ dns_pihole_timezone }}"
      FTLCONF_webserver_api_password: "{{ dns_pihole_web_password }}"
      FTLCONF_dns_listeningMode: "ALL"
      FTLCONF_dns_upstreams: "{{ dns_upstream_servers | join(';') }}"
      FTLCONF_dns_hosts: "{% for r in dns_custom_records %}{{ r.ip }} {{ r.host }}{% if not loop.last %};{% endif %}{% endfor %}"
    volumes:
      - "{{ dns_pihole_data_dir }}/etc-pihole:/etc/pihole"
      - "{{ dns_pihole_data_dir }}/etc-dnsmasq.d:/etc/dnsmasq.d"
    cap_add:
      - NET_ADMIN
      - SYS_TIME
EOF

# ============================================================
# ROLE: proxy (Nginx reverse proxy)
# ============================================================
echo "==> Writing roles/proxy"

cat > ansible-deployment/roles/proxy/meta/main.yml <<'EOF'
galaxy_info:
  author: Cisco Branch IaC Demo
  description: Nginx reverse proxy with dynamic branch-aware routing
  license: MIT
  min_ansible_version: "2.17"
dependencies:
  - role: common
EOF

cat > ansible-deployment/roles/proxy/defaults/main.yml <<'EOF'
---
proxy_packages:
  - nginx
  - openssl

proxy_ssl_dir: /etc/nginx/ssl
proxy_domain: "{{ branch.public_exposure.public_hostname | regex_replace('^www\\.', '') }}"

# Route table — generated from branch config
# Each entry: { subdomain, backend_ip, backend_port }
# Computed in tasks/main.yml
EOF

cat > ansible-deployment/roles/proxy/handlers/main.yml <<'EOF'
---
- name: reload nginx
  ansible.builtin.systemd:
    name: nginx
    state: reloaded
  become: true

- name: restart nginx
  ansible.builtin.systemd:
    name: nginx
    state: restarted
  become: true
EOF

cat > ansible-deployment/roles/proxy/tasks/main.yml <<'EOF'
---
- name: "Install Nginx"
  ansible.builtin.apt:
    name: "{{ proxy_packages }}"
    state: present
  become: true

- name: "Create SSL directory"
  ansible.builtin.file:
    path: "{{ proxy_ssl_dir }}"
    state: directory
    mode: "0755"
  become: true

- name: "Generate self-signed cert if no Let's Encrypt cert present"
  ansible.builtin.command: >
    openssl req -x509 -nodes -days 365 -newkey rsa:2048
      -keyout {{ proxy_ssl_dir }}/privkey.pem
      -out {{ proxy_ssl_dir }}/fullchain.pem
      -subj "/C=IT/CN={{ proxy_domain }}"
  args:
    creates: "{{ proxy_ssl_dir }}/fullchain.pem"
  become: true

- name: "Compute proxy routing table"
  ansible.builtin.set_fact:
    proxy_routes:
      - { subdomain: "intranet", backend: "{{ branch.services.intranet.ip }}", port: 80 }
      - { subdomain: "files",    backend: "{{ branch.services.fileserver.ip }}", port: 80 }
      - { subdomain: "proxy",    backend: "127.0.0.1", port: 80 }

- name: "Deploy main nginx.conf (minimal, we only care about vhosts)"
  ansible.builtin.template:
    src: nginx.conf.j2
    dest: /etc/nginx/nginx.conf
    backup: true
    mode: "0644"
  become: true
  notify: reload nginx

- name: "Deploy branch vhost file"
  ansible.builtin.template:
    src: branch.conf.j2
    dest: /etc/nginx/sites-available/branch.conf
    mode: "0644"
  become: true
  notify: reload nginx

- name: "Enable branch vhost"
  ansible.builtin.file:
    src: /etc/nginx/sites-available/branch.conf
    dest: /etc/nginx/sites-enabled/branch.conf
    state: link
    force: true
  become: true
  notify: reload nginx

- name: "Disable default site"
  ansible.builtin.file:
    path: /etc/nginx/sites-enabled/default
    state: absent
  become: true
  notify: reload nginx

- name: "Ensure nginx is enabled and running"
  ansible.builtin.systemd:
    name: nginx
    enabled: true
    state: started
  become: true

- name: "Validate nginx config"
  ansible.builtin.command: nginx -t
  register: nginx_test
  changed_when: false
  become: true
EOF

cat > ansible-deployment/roles/proxy/templates/nginx.conf.j2 <<'EOF'
# {{ ansible_managed }}
user www-data;
worker_processes auto;
pid /run/nginx.pid;

events {
    worker_connections 1024;
}

http {
    sendfile on;
    tcp_nopush on;
    types_hash_max_size 2048;
    server_tokens off;

    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers on;

    access_log /var/log/nginx/access.log;
    error_log  /var/log/nginx/error.log;

    gzip on;

    include /etc/nginx/conf.d/*.conf;
    include /etc/nginx/sites-enabled/*;
}
EOF

cat > ansible-deployment/roles/proxy/templates/branch.conf.j2 <<'EOF'
# {{ ansible_managed }}
# Branch: {{ branch.metadata.display_name }} ({{ branch.metadata.name }})

# HTTP → HTTPS redirect
server {
    listen 80 default_server;
    server_name _;
    return 301 https://$host$request_uri;
}

{% for route in proxy_routes %}
# --- {{ route.subdomain }}.{{ proxy_domain }} ---
server {
    listen 443 ssl;
    server_name {{ route.subdomain }}.{{ proxy_domain }};

    ssl_certificate     {{ proxy_ssl_dir }}/fullchain.pem;
    ssl_certificate_key {{ proxy_ssl_dir }}/privkey.pem;

    location / {
        proxy_pass http://{{ route.backend }}:{{ route.port }};
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}

{% endfor %}
EOF

# ============================================================
# ROLE: radius (FreeRADIUS)
# ============================================================
echo "==> Writing roles/radius"

cat > ansible-deployment/roles/radius/meta/main.yml <<'EOF'
galaxy_info:
  author: Cisco Branch IaC Demo
  description: FreeRADIUS 3.2.x with BlastRADIUS mitigation
  license: MIT
  min_ansible_version: "2.17"
dependencies:
  - role: common
EOF

cat > ansible-deployment/roles/radius/defaults/main.yml <<'EOF'
---
radius_packages:
  - freeradius
  - freeradius-utils

radius_client_secret: "{{ lookup('env', 'DEFAULT_RADIUS_CLIENT_SECRET') | default('Secret123!', true) }}"
radius_user_password: "{{ lookup('env', 'DEFAULT_RADIUS_USER_PASSWORD') | default('RadiusUser!', true) }}"

# RADIUS clients — the Meraki MX on the corporate VLAN
radius_clients:
  - name: "meraki-mx-corp"
    ip: "{{ branch.network.vlans.corporate.appliance_ip }}"
    secret: "{{ radius_client_secret }}"
  - name: "corporate-subnet"
    ip: "{{ branch.network.vlans.corporate.subnet }}"
    secret: "{{ radius_client_secret }}"

# Demo users
radius_users:
  - { username: "jdoe",   password: "{{ radius_user_password }}", group: "employees" }
  - { username: "asmith", password: "{{ radius_user_password }}", group: "employees" }
  - { username: "itadmin", password: "{{ radius_user_password }}", group: "admins" }

radius_config_dir: /etc/freeradius/3.0
EOF

cat > ansible-deployment/roles/radius/handlers/main.yml <<'EOF'
---
- name: restart freeradius
  ansible.builtin.systemd:
    name: freeradius
    state: restarted
  become: true
EOF

cat > ansible-deployment/roles/radius/tasks/main.yml <<'EOF'
---
- name: "Install FreeRADIUS"
  ansible.builtin.apt:
    name: "{{ radius_packages }}"
    state: present
  become: true

- name: "Deploy clients.conf (BlastRADIUS-hardened)"
  ansible.builtin.template:
    src: clients.conf.j2
    dest: "{{ radius_config_dir }}/clients.conf"
    owner: freerad
    group: freerad
    mode: "0640"
    backup: true
  become: true
  notify: restart freeradius

- name: "Deploy users file"
  ansible.builtin.template:
    src: authorize.j2
    dest: "{{ radius_config_dir }}/mods-config/files/authorize"
    owner: freerad
    group: freerad
    mode: "0640"
    backup: true
  become: true
  notify: restart freeradius

- name: "Ensure FreeRADIUS is enabled and running"
  ansible.builtin.systemd:
    name: freeradius
    enabled: true
    state: started
  become: true

- name: "Flush handlers to apply config immediately"
  ansible.builtin.meta: flush_handlers

- name: "Verify RADIUS is listening on UDP 1812"
  ansible.builtin.shell: "ss -ulnp | grep ':1812'"
  register: radius_listen
  changed_when: false
  failed_when: radius_listen.rc != 0
  become: true

- name: "Show listening ports"
  ansible.builtin.debug:
    msg: "{{ radius_listen.stdout_lines }}"
EOF

cat > ansible-deployment/roles/radius/templates/clients.conf.j2 <<'EOF'
# {{ ansible_managed }}
# Branch: {{ branch.metadata.display_name }}
#
# BlastRADIUS (CVE-2024-3596) mitigation:
# require_message_authenticator = yes on EVERY client.

{% for client in radius_clients %}
client {{ client.name }} {
    ipaddr = {{ client.ip }}
    secret = {{ client.secret }}
    require_message_authenticator = yes
    nas_type = cisco
}

{% endfor %}
EOF

cat > ansible-deployment/roles/radius/templates/authorize.j2 <<'EOF'
# {{ ansible_managed }}
# Branch: {{ branch.metadata.display_name }}
# User database (PAP for demo; production would use EAP-TLS / MSCHAPv2 against AD)

{% for u in radius_users %}
{{ u.username }}  Cleartext-Password := "{{ u.password }}"
    Reply-Message := "Welcome {{ u.username }} (group: {{ u.group }})"

{% endfor %}
EOF

# ============================================================
# ROLE: intranet (Docker + themed static portal)
# ============================================================
echo "==> Writing roles/intranet"

cat > ansible-deployment/roles/intranet/meta/main.yml <<'EOF'
galaxy_info:
  author: Cisco Branch IaC Demo
  description: Internal corporate intranet portal (nginx + static site in Docker)
  license: MIT
  min_ansible_version: "2.17"
dependencies:
  - role: common
EOF

cat > ansible-deployment/roles/intranet/defaults/main.yml <<'EOF'
---
intranet_packages:
  - docker.io
  - docker-compose-v2

intranet_data_dir: "/opt/intranet"
intranet_image: "nginx:alpine"
intranet_port: 80
EOF

cat > ansible-deployment/roles/intranet/handlers/main.yml <<'EOF'
---
- name: restart intranet
  ansible.builtin.shell: "docker compose -f {{ intranet_data_dir }}/docker-compose.yml restart"
  become: true
EOF

cat > ansible-deployment/roles/intranet/tasks/main.yml <<'EOF'
---
- name: "Install Docker"
  ansible.builtin.apt:
    name: "{{ intranet_packages }}"
    state: present
  become: true

- name: "Ensure Docker is running"
  ansible.builtin.systemd:
    name: docker
    enabled: true
    state: started
  become: true

- name: "Create intranet data directory"
  ansible.builtin.file:
    path: "{{ intranet_data_dir }}/html"
    state: directory
    mode: "0755"
    recurse: true
  become: true

- name: "Deploy index.html (corporate portal)"
  ansible.builtin.template:
    src: index.html.j2
    dest: "{{ intranet_data_dir }}/html/index.html"
    mode: "0644"
  become: true
  notify: restart intranet

- name: "Deploy docker-compose.yml"
  ansible.builtin.template:
    src: docker-compose.yml.j2
    dest: "{{ intranet_data_dir }}/docker-compose.yml"
    mode: "0644"
  become: true
  notify: restart intranet

- name: "Start intranet container"
  ansible.builtin.shell: "docker compose -f {{ intranet_data_dir }}/docker-compose.yml up -d"
  become: true
  args:
    chdir: "{{ intranet_data_dir }}"

- name: "Wait for intranet HTTP"
  ansible.builtin.wait_for:
    host: "127.0.0.1"
    port: "{{ intranet_port }}"
    delay: 3
    timeout: 30
EOF

cat > ansible-deployment/roles/intranet/templates/docker-compose.yml.j2 <<'EOF'
# {{ ansible_managed }}
services:
  intranet:
    container_name: intranet
    image: {{ intranet_image }}
    restart: unless-stopped
    ports:
      - "{{ intranet_port }}:80"
    volumes:
      - "{{ intranet_data_dir }}/html:/usr/share/nginx/html:ro"
EOF

cat > ansible-deployment/roles/intranet/templates/index.html.j2 <<'EOF'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>{{ branch.metadata.display_name }} — Corporate Intranet</title>
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <script src="https://cdn.tailwindcss.com"></script>
</head>
<body class="bg-slate-50 min-h-screen">
  <header class="bg-gradient-to-r from-blue-900 to-blue-700 text-white py-10 shadow-lg">
    <div class="container mx-auto px-6">
      <h1 class="text-4xl font-bold">Welcome to {{ branch.metadata.display_name }}</h1>
      <p class="mt-2 text-blue-100 text-lg">{{ branch.metadata.location }} &middot; Corporate Intranet</p>
    </div>
  </header>

  <main class="container mx-auto px-6 py-10">
    <section class="grid grid-cols-1 md:grid-cols-3 gap-6">
      <div class="bg-white p-6 rounded-xl shadow hover:shadow-md transition">
        <h3 class="text-xl font-semibold text-slate-800 mb-2">📁 File Shares</h3>
        <p class="text-slate-600 text-sm mb-3">
          Access departmental shares: Finance, HR, IT.
        </p>
        <code class="text-xs text-slate-500">\\{{ branch.services.fileserver.ip }}\finance</code>
      </div>

      <div class="bg-white p-6 rounded-xl shadow hover:shadow-md transition">
        <h3 class="text-xl font-semibold text-slate-800 mb-2">📶 Corporate Wi-Fi</h3>
        <p class="text-slate-600 text-sm mb-3">
          Connect via 802.1X using your corporate credentials.
        </p>
        <code class="text-xs text-slate-500">SSID: Corp-Employee-{{ branch.metadata.name | capitalize }}</code>
      </div>

      <div class="bg-white p-6 rounded-xl shadow hover:shadow-md transition">
        <h3 class="text-xl font-semibold text-slate-800 mb-2">🌐 Public Site</h3>
        <p class="text-slate-600 text-sm mb-3">
          Our external presence, hosted from this branch.
        </p>
        <a href="https://{{ branch.public_exposure.public_hostname }}"
           class="text-blue-600 text-sm hover:underline">{{ branch.public_exposure.public_hostname }}</a>
      </div>
    </section>

    <section class="mt-12 bg-white p-8 rounded-xl shadow">
      <h2 class="text-2xl font-bold text-slate-800 mb-4">Branch Information</h2>
      <dl class="grid grid-cols-1 md:grid-cols-2 gap-4 text-sm">
        <div><dt class="text-slate-500">Location</dt><dd class="font-medium">{{ branch.metadata.location }}</dd></div>
        <div><dt class="text-slate-500">Timezone</dt><dd class="font-medium">{{ branch.metadata.timezone }}</dd></div>
        <div><dt class="text-slate-500">Network</dt><dd class="font-medium">{{ branch.network.supernet }}</dd></div>
        <div><dt class="text-slate-500">Owner</dt><dd class="font-medium">{{ branch.metadata.owner }}</dd></div>
      </dl>
    </section>
  </main>

  <footer class="mt-10 py-6 text-center text-sm text-slate-500">
    Deployed via Cisco Branch IaC Demo &middot; Generated {{ ansible_date_time.iso8601 | default('now') }}
  </footer>
</body>
</html>
EOF

# ============================================================
# ROLE: web_public (DMZ public-facing web server)
# ============================================================
echo "==> Writing roles/web_public"

cat > ansible-deployment/roles/web_public/meta/main.yml <<'EOF'
galaxy_info:
  author: Cisco Branch IaC Demo
  description: Public DMZ web server (marketing site)
  license: MIT
  min_ansible_version: "2.17"
dependencies:
  - role: common
EOF

cat > ansible-deployment/roles/web_public/defaults/main.yml <<'EOF'
---
web_public_packages:
  - docker.io
  - docker-compose-v2

web_public_data_dir: "/opt/web-public"
web_public_image: "nginx:alpine"
web_public_port: 80

# Company identity for the public site
web_public_company_name: "Acme Corp"
web_public_company_tagline: "Innovating for a connected world"
EOF

cat > ansible-deployment/roles/web_public/handlers/main.yml <<'EOF'
---
- name: restart web_public
  ansible.builtin.shell: "docker compose -f {{ web_public_data_dir }}/docker-compose.yml restart"
  become: true
EOF

cat > ansible-deployment/roles/web_public/tasks/main.yml <<'EOF'
---
- name: "Install Docker"
  ansible.builtin.apt:
    name: "{{ web_public_packages }}"
    state: present
  become: true

- name: "Ensure Docker is running"
  ansible.builtin.systemd:
    name: docker
    enabled: true
    state: started
  become: true

- name: "Create web-public data directory"
  ansible.builtin.file:
    path: "{{ web_public_data_dir }}/html"
    state: directory
    mode: "0755"
    recurse: true
  become: true

- name: "Deploy index.html (marketing site)"
  ansible.builtin.template:
    src: index.html.j2
    dest: "{{ web_public_data_dir }}/html/index.html"
    mode: "0644"
  become: true
  notify: restart web_public

- name: "Deploy docker-compose.yml"
  ansible.builtin.template:
    src: docker-compose.yml.j2
    dest: "{{ web_public_data_dir }}/docker-compose.yml"
    mode: "0644"
  become: true
  notify: restart web_public

- name: "Start web-public container"
  ansible.builtin.shell: "docker compose -f {{ web_public_data_dir }}/docker-compose.yml up -d"
  become: true
  args:
    chdir: "{{ web_public_data_dir }}"

- name: "Wait for HTTP response"
  ansible.builtin.wait_for:
    host: "127.0.0.1"
    port: "{{ web_public_port }}"
    delay: 3
    timeout: 30
EOF

cat > ansible-deployment/roles/web_public/templates/docker-compose.yml.j2 <<'EOF'
# {{ ansible_managed }}
services:
  web-public:
    container_name: web-public
    image: {{ web_public_image }}
    restart: unless-stopped
    ports:
      - "{{ web_public_port }}:80"
    volumes:
      - "{{ web_public_data_dir }}/html:/usr/share/nginx/html:ro"
EOF

cat > ansible-deployment/roles/web_public/templates/index.html.j2 <<'EOF'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>{{ web_public_company_name }}</title>
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <script src="https://cdn.tailwindcss.com"></script>
</head>
<body class="bg-white text-slate-800">
  <nav class="bg-slate-900 text-white py-4">
    <div class="container mx-auto px-6 flex justify-between items-center">
      <span class="text-xl font-bold">{{ web_public_company_name }}</span>
      <div class="space-x-6 text-sm">
        <a href="#products" class="hover:text-blue-300">Products</a>
        <a href="#about" class="hover:text-blue-300">About</a>
        <a href="#contact" class="hover:text-blue-300">Contact</a>
      </div>
    </div>
  </nav>

  <section class="bg-gradient-to-br from-blue-600 to-indigo-700 text-white py-24">
    <div class="container mx-auto px-6 text-center">
      <h1 class="text-5xl font-bold mb-4">{{ web_public_company_name }}</h1>
      <p class="text-xl text-blue-100">{{ web_public_company_tagline }}</p>
      <button class="mt-8 bg-white text-blue-700 px-6 py-3 rounded-lg font-semibold hover:bg-blue-50 transition">
        Learn More
      </button>
    </div>
  </section>

  <section id="products" class="py-20">
    <div class="container mx-auto px-6">
      <h2 class="text-3xl font-bold text-center mb-12">Our Products</h2>
      <div class="grid grid-cols-1 md:grid-cols-3 gap-8">
        <div class="bg-slate-50 p-6 rounded-xl">
          <h3 class="text-xl font-semibold mb-2">Cloud Platform</h3>
          <p class="text-slate-600 text-sm">Scalable infrastructure for modern workloads.</p>
        </div>
        <div class="bg-slate-50 p-6 rounded-xl">
          <h3 class="text-xl font-semibold mb-2">Network Solutions</h3>
          <p class="text-slate-600 text-sm">Secure, software-defined networking.</p>
        </div>
        <div class="bg-slate-50 p-6 rounded-xl">
          <h3 class="text-xl font-semibold mb-2">Managed Services</h3>
          <p class="text-slate-600 text-sm">24/7 support from our global team.</p>
        </div>
      </div>
    </div>
  </section>

  <section id="about" class="bg-slate-100 py-20">
    <div class="container mx-auto px-6 text-center">
      <h2 class="text-3xl font-bold mb-6">About Us</h2>
      <p class="max-w-2xl mx-auto text-slate-600">
        {{ web_public_company_name }} serves customers from offices worldwide.
        This site is hosted from our {{ branch.metadata.display_name }}, showcasing
        our infrastructure-as-code capabilities.
      </p>
    </div>
  </section>

  <section id="contact" class="py-20">
    <div class="container mx-auto px-6 text-center">
      <h2 class="text-3xl font-bold mb-6">Contact</h2>
      <p class="text-slate-600">hello@{{ branch.public_exposure.public_hostname | regex_replace('^www\\.', '') }}</p>
    </div>
  </section>

  <footer class="bg-slate-900 text-slate-400 py-8 text-center text-sm">
    &copy; {{ ansible_date_time.year | default('2026') }} {{ web_public_company_name }} &middot; All rights reserved.
  </footer>
</body>
</html>
EOF

# ============================================================
# PLAYBOOKS
# ============================================================
echo "==> Writing playbooks"

# Reusable macro: branch loader pre-tasks
_write_playbook() {
  local svc=$1
  local role=$2
  local host_group=$3
  cat > "ansible-deployment/playbooks/deploy_${svc}.yml" <<EOF
---
- name: "PREFLIGHT | Wait for SSH on ${host_group}"
  hosts: ${host_group}
  gather_facts: false
  tasks:
    - name: "Wait for SSH"
      ansible.builtin.wait_for_connection:
        delay: 3
        timeout: 600
        sleep: 5

- name: "Deploy ${svc}"
  hosts: ${host_group}
  become: false
  vars:
    branch_name: "{{ lookup('env', 'BRANCH_NAME') | default('milan', true) }}"
  pre_tasks:
    - name: "Load branch definition"
      ansible.builtin.include_vars:
        file: "{{ playbook_dir }}/../../branches/{{ branch_name }}.yml"
        name: branch

    - name: "Load branch secrets (if present)"
      ansible.builtin.include_vars:
        file: "{{ playbook_dir }}/../../branches/{{ branch_name }}.secrets.yml"
        name: branch_secrets
      failed_when: false
      ignore_errors: true

    - name: "Announce"
      ansible.builtin.debug:
        msg: "Deploying ${svc} for branch '{{ branch.metadata.display_name }}'"
  roles:
    - ${role}
EOF
}

_write_playbook dns         dns         dns_servers
_write_playbook proxy       proxy       proxy
_write_playbook radius      radius      radius
_write_playbook intranet    intranet    intranet
_write_playbook web_public  web_public  web_public

# ============================================================
# Master site.yml — full branch configuration
# ============================================================
echo "==> Writing master site.yml"
cat > ansible-deployment/site.yml <<'EOF'
---
# ============================================================
# Master playbook — full branch configuration
# ============================================================
# Execution order (dependency-aware):
#   1. DNS          — foundation for name resolution
#   2. Proxy        — routing layer (referenced by DNS records)
#   3. Fileserver   — core corporate service
#   4. RADIUS       — network auth
#   5. Intranet     — internal portal (routed via proxy)
#   6. Web Public   — DMZ-facing site
# ============================================================

- ansible.builtin.import_playbook: playbooks/deploy_dns.yml
- ansible.builtin.import_playbook: playbooks/deploy_proxy.yml
- ansible.builtin.import_playbook: playbooks/deploy_fileserver.yml
- ansible.builtin.import_playbook: playbooks/deploy_radius.yml
- ansible.builtin.import_playbook: playbooks/deploy_intranet.yml
- ansible.builtin.import_playbook: playbooks/deploy_web_public.yml
EOF

# ============================================================
# Touch placeholder vars/main.yml files
# ============================================================
for role in dns proxy radius intranet web_public; do
  touch "ansible-deployment/roles/${role}/vars/main.yml"
done

# ============================================================
# Syntax check all playbooks
# ============================================================
echo ""
echo "==> Running Ansible syntax checks on all new playbooks"
source infra-env/bin/activate

cp ansible-deployment/inventory/hosts.ini.example ansible-deployment/inventory/hosts.ini.syntaxcheck

(
  cd ansible-deployment
  export ANSIBLE_CONFIG="${ANSIBLE_DIR}/ansible.cfg"

  for pb in deploy_dns deploy_proxy deploy_radius deploy_intranet deploy_web_public; do
    echo "  → ${pb}.yml"
    ansible-playbook "playbooks/${pb}.yml" \
      --syntax-check \
      -i inventory/hosts.ini.syntaxcheck \
      -e branch_name=milan
  done

  echo "  → site.yml"
  ansible-playbook site.yml \
    --syntax-check \
    -i inventory/hosts.ini.syntaxcheck \
    -e branch_name=milan
)

rm ansible-deployment/inventory/hosts.ini.syntaxcheck
echo ""
echo "✓ All syntax checks passed"

# ============================================================
# Summary
# ============================================================
echo ""
echo "============================================================"
echo "✓ Phase 4B complete!"
echo "============================================================"
echo ""
echo "What was built:"
echo "  Roles:"
echo "    - roles/dns         (Pi-hole in Docker, HA-ready)"
echo "    - roles/proxy       (Nginx with dynamic routing)"
echo "    - roles/radius      (FreeRADIUS + BlastRADIUS hardening)"
echo "    - roles/intranet    (Themed corporate portal)"
echo "    - roles/web_public  (Marketing site in DMZ)"
echo ""
echo "  Playbooks:"
echo "    - playbooks/deploy_dns.yml"
echo "    - playbooks/deploy_proxy.yml"
echo "    - playbooks/deploy_radius.yml"
echo "    - playbooks/deploy_intranet.yml"
echo "    - playbooks/deploy_web_public.yml"
echo ""
echo "  Master playbook:"
echo "    - site.yml (orchestrates all 6 services)"
echo ""
echo "NEXT STEPS:"
echo ""
echo "1. Review the roles and templates"
echo ""
echo "2. You can't fully run these yet (no VMs until Phase 5),"
echo "   but you CAN test against existing VMs manually:"
echo "   cd ansible-deployment"
echo "   cp inventory/hosts.ini.example inventory/hosts.ini"
echo "   # edit hosts.ini with real IPs"
echo "   ansible-playbook playbooks/deploy_intranet.yml -e branch_name=milan"
echo ""
echo "3. Commit:"
echo "   git add ."
echo "   git commit -m 'Phase 4B: dns, proxy, radius, intranet, web_public roles'"
echo "   git push"
echo ""
echo "4. When ready, ask for Phase 5 (Terraform Proxmox VMs)."
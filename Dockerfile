FROM redhat/ubi9-init:9.7
LABEL maintainer="lotusnoir"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV container=docker
ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8
STOPSIGNAL SIGRTMIN+3

# Without a subscription, UBI only provides a small part of the RHEL packages: the missing ones come from
# Rocky Linux and EPEL. A higher "priority" value is a lower priority: the packages of Red Hat always win
RUN for repo in BaseOS AppStream CRB; do \
        printf '%s\n' "[rocky-${repo,,}]" "name=Rocky Linux \$releasever - ${repo}" \
            "baseurl=https://dl.rockylinux.org/pub/rocky/9/${repo}/\$basearch/os/" \
            'enabled=1' 'gpgcheck=1' 'priority=200' 'exclude=redhat-release* rocky-release* rocky-repos* rocky-gpg-keys*' \
            'gpgkey=https://dl.rockylinux.org/pub/rocky/RPM-GPG-KEY-Rocky-9' ''; \
    done > /etc/yum.repos.d/rocky.repo \
    && dnf -y install https://dl.fedoraproject.org/pub/epel/epel-release-latest-9.noarch.rpm \
    && sed -i '/^\[epel\]/a priority=210' /etc/yum.repos.d/epel.repo

# Ansible itself runs on the controller: only Python is needed here.
# The repository metadata stay in the image: dnf only downloads again what has changed since the build
RUN echo 'max_parallel_downloads=10' >> /etc/dnf/dnf.conf \
    && dnf -y update \
    && dnf -y install \
        cronie dbus gnupg2 hostname initscripts iproute kmod less \
        logrotate openssh-clients openssh-server procps-ng python3-cryptography python3-pip sudo tar vim wget \
        which \
    && dnf clean all \
    && dnf makecache \
    && rm -rf /tmp/* /var/tmp/* /usr/share/doc/* /usr/share/man/*

# These services cannot create their own namespaces in a container
RUN sed -i 's/PrivateNetwork=yes/PrivateNetwork=no/; s/PrivateDevices=yes/PrivateDevices=no/' \
        /lib/systemd/system/systemd-{localed,hostnamed,timedated}.service

# Test only, NEVER reuse this image elsewhere: sudo without authentication for "become",
# and SSH connections (sshd is installed but not started, and has no host keys).
# The AppArmor profile of unix_chkpwd on Ubuntu hosts prevents the default PAM stack from reading /etc/shadow
RUN printf 'auth sufficient pam_permit.so\naccount sufficient pam_permit.so\nsession sufficient pam_permit.so\n' \
    | tee /etc/pam.d/sshd > /etc/pam.d/sudo

# Last step on systemd: a package upgrade puts these links back.
# Nothing here belongs to a container (udev, getty, sysctl, kernel modules, mounts), and each extra
# service uses inotify instances, limited to 128 for all the containers of a host by default
RUN find /lib/systemd/system/sysinit.target.wants -mindepth 1 ! -name systemd-tmpfiles-setup.service -delete \
    && rm -f /etc/systemd/system/*.wants/* \
        /lib/systemd/system/multi-user.target.wants/* \
        /lib/systemd/system/local-fs.target.wants/* \
        /lib/systemd/system/basic.target.wants/* \
        /lib/systemd/system/sockets.target.wants/*udev* \
        /lib/systemd/system/sockets.target.wants/*initctl* \
    && systemctl enable dbus.socket

# No VOLUME: Molecule never removes them, each run would leave orphans. systemd mounts /run itself (--privileged)
ENTRYPOINT ["/lib/systemd/systemd"]

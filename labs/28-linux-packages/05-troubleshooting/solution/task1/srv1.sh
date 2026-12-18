sed -i 's#^baseurl=.*#baseurl=http://repo1.lab.example/el10#' /etc/yum.repos.d/company.repo
dnf -y install jq

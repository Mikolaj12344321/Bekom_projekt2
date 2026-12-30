#!/usr/bin/env python3
"""Zmiana konfiguracji pakietu managera, agent dostaje minimalną politykę lab."""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
import re

CONF = Path("/var/ossec/etc/ossec.conf")
role = sys.argv[1]
if role == "manager":
    raw = re.sub(r"<\?xml[^?]*\?>", "", CONF.read_text())
    root = ET.fromstring("<root>" + raw + "</root>")
    main = root.find("ossec_config")
    if main is None:
        raise ValueError("Brak ossec_config")
    def replace(name, xml):
        for config in root.findall("ossec_config"):
            for element in config.findall(name):
                config.remove(element)
        main.append(ET.fromstring(xml))
    replace("remote", """<remote>
      <connection>secure</connection><port>1514</port><protocol>tcp</protocol>
      <local_ip>10.10.60.20</local_ip>
    </remote>""")
    replace("auth", """<auth>
      <disabled>no</disabled><remote_enrollment>yes</remote_enrollment><port>1515</port>
      <use_source_ip>yes</use_source_ip><use_password>yes</use_password>
      <force><enabled>no</enabled></force>
      <ssl_manager_cert>etc/bekom-enroll.crt</ssl_manager_cert>
      <ssl_manager_key>etc/bekom-enroll.key</ssl_manager_key>
    </auth>""")
    replace("vulnerability-detection", "<vulnerability-detection><enabled>no</enabled></vulnerability-detection>")
    replace("indexer", "<indexer><enabled>no</enabled></indexer>")
    replace("rootcheck", "<rootcheck><disabled>yes</disabled></rootcheck>")
    replace("syscheck", "<syscheck><disabled>yes</disabled></syscheck>")
    replace("sca", "<sca><enabled>no</enabled></sca>")
    replace("active-response", "<active-response><disabled>yes</disabled></active-response>")
    for glob in root.findall(".//global"):
        for name, value in (("jsonout_output","yes"), ("email_notification","no")):
            item = glob.find(name)
            if item is None:
                item = ET.SubElement(glob, name)
            item.text = value
    for alerts in root.findall(".//alerts"):
        item = alerts.find("log_alert_level")
        if item is None:
            item = ET.SubElement(alerts, "log_alert_level")
        item.text = "3"
    for wodle in root.findall(".//wodle"):
        if wodle.get("name") in {"syscollector","osquery","cis-cat"}:
            item = wodle.find("disabled")
            if item is None:
                item = ET.SubElement(wodle, "disabled")
            item.text = "yes"
    ET.indent(root, space="  ")
    CONF.write_text("\n".join(ET.tostring(c, encoding="unicode") for c in root) + "\n")
else:
    if role not in {"pc01","pc02","app01"}:
        raise ValueError(role)
    app = '<directories check_all="yes" realtime="yes" report_changes="no">/opt/bekom-app</directories>' if role == "app01" else ""
    CONF.write_text(f"""<ossec_config>
  <client><server><address>10.10.60.20</address><port>1514</port><protocol>tcp</protocol></server>
    <notify_time>10</notify_time><time-reconnect>20</time-reconnect>
    <enrollment><enabled>no</enabled></enrollment>
  </client>
  <client_buffer><disabled>no</disabled><queue_size>5000</queue_size><events_per_second>100</events_per_second></client_buffer>
  <syscheck>
    <disabled>no</disabled><frequency>3600</frequency><scan_on_start>yes</scan_on_start>
    <directories check_all="yes" realtime="yes" report_changes="no">/etc,/usr/local/bin,/var/spool/cron</directories>
    {app}
    <ignore>/etc/mtab</ignore><ignore>/etc/resolv.conf</ignore>
  </syscheck>
  <rootcheck><disabled>yes</disabled></rootcheck>
  <sca><enabled>yes</enabled><scan_on_start>yes</scan_on_start><interval>12h</interval></sca>
  <wodle name="syscollector"><disabled>no</disabled><interval>1h</interval><scan_on_start>yes</scan_on_start></wodle>
  <localfile><log_format>syslog</log_format><location>/var/log/sshd.log</location>
    <out_format>$(timestamp) $(hostname) sshd: $(log)</out_format>
  </localfile>
  <active-response><disabled>yes</disabled></active-response>
</ossec_config>
""")

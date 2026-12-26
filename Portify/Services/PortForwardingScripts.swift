import Foundation

/// The scripts Portify runs as administrator to forward port 80 to the proxy.
/// They are fixed text: nothing the user types ends up in them.
enum PortForwardingScripts {
    static let anchorPath = "/etc/pf.anchors/portify"
    static let daemonLabel = "com.portify.portforwarding"
    static let daemonPath = "/Library/LaunchDaemons/com.portify.portforwarding.plist"

    /// macOS loads pf's rules at startup but doesn't turn pf on, so forwarding would stop after a
    /// restart. This runs once at startup, and only runs Apple's pfctl with a root-owned file.
    static let daemonPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Label</key><string>\(daemonLabel)</string>
        <key>ProgramArguments</key>
        <array>
            <string>/sbin/pfctl</string>
            <string>-E</string>
            <string>-a</string>
            <string>portify</string>
            <string>-f</string>
            <string>\(anchorPath)</string>
        </array>
        <key>RunAtLoad</key><true/>
    </dict>
    </plist>
    """

    // pf requires translation rules (rdr-anchor) before filter rules (anchor), so the
    // rdr-anchor must sit next to Apple's; appending it makes pf reject the whole file.
    static let install = #"""
    #!/bin/bash
    set -e
    mkdir -p /etc/pf.anchors
    cat > \#(anchorPath) << 'ANCHOR'
    rdr pass on lo0 inet proto tcp from any to 127.0.0.1 port 80 -> 127.0.0.1 port 8080
    rdr pass on lo0 inet proto tcp from any to 127.0.0.1 port 443 -> 127.0.0.1 port 8443
    ANCHOR
    chown root:wheel \#(anchorPath)
    chmod 644 \#(anchorPath)
    new_conf=$(mktemp)
    trap 'rm -f "$new_conf"' EXIT
    awk '
        /portify/ { next }
        { print }
        /^rdr-anchor "com\.apple\/\*"/ { print "rdr-anchor \"portify\"" }
        END { print "load anchor \"portify\" from \"\#(anchorPath)\"" }
    ' /etc/pf.conf > "$new_conf"
    grep -q '^rdr-anchor "portify"' "$new_conf"
    pfctl -nf "$new_conf"
    [ -e /etc/pf.conf.portify-backup ] || cp /etc/pf.conf /etc/pf.conf.portify-backup
    cat "$new_conf" > /etc/pf.conf
    pfctl -f /etc/pf.conf

    cat > \#(daemonPath) << 'PLIST'
    \#(daemonPlist)
    PLIST
    chown root:wheel \#(daemonPath)
    chmod 644 \#(daemonPath)
    plutil -lint \#(daemonPath)
    launchctl bootout system/\#(daemonLabel) 2>/dev/null || true
    launchctl enable system/\#(daemonLabel)
    launchctl bootstrap system \#(daemonPath)
    """#

    /// Undoes `install`. Leaves pf itself on, because other software may be using it.
    static let remove = #"""
    #!/bin/bash
    set -e
    launchctl bootout system/\#(daemonLabel) 2>/dev/null || true
    rm -f \#(daemonPath)
    new_conf=$(mktemp)
    trap 'rm -f "$new_conf"' EXIT
    awk '!/portify/' /etc/pf.conf > "$new_conf"
    pfctl -nf "$new_conf"
    cat "$new_conf" > /etc/pf.conf
    pfctl -a portify -F all
    pfctl -f /etc/pf.conf
    rm -f \#(anchorPath)
    """#
}

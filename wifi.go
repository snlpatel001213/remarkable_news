package main

import (
	"fmt"
	"os"
	"strings"

	"github.com/godbus/dbus"
)

func notifyOnline(x chan int) {
	select {
	case x <- 0:
	default:
	}
}

func nmStateIsOnline(val interface{}) bool {
	switch v := val.(type) {
	case uint32:
		// NM_STATE_CONNECTED_SITE (60) or NM_STATE_CONNECTED_GLOBAL (70)
		return v >= 60
	case int32:
		return v >= 60
	case int:
		return v >= 60
	case uint64:
		return v >= 60
	}
	return false
}

func wait_online(x chan int) {
	// Monitor both NetworkManager (reMarkable Paper Pro OS 3.29+) and
	// systemd-networkd (legacy rM1/rM2) over the system D-Bus.
	conn, err := dbus.SystemBus()
	if err != nil {
		fmt.Fprintln(os.Stderr, "Failed to connect to system bus:", err)
		os.Exit(1)
	}

	rules := []string{
		"type='signal',interface='org.freedesktop.NetworkManager',member='StateChanged'",
		"type='signal',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',arg0='org.freedesktop.NetworkManager'",
		"type='signal',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',arg0='org.freedesktop.network1.Link'",
		"type='signal',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',arg0='org.freedesktop.network1.Manager'",
	}
	for _, rule := range rules {
		call := conn.BusObject().Call("org.freedesktop.DBus.AddMatch", 0, rule)
		if call.Err != nil {
			fmt.Fprintln(os.Stderr, "Failed to add dbus match rule:", call.Err)
			os.Exit(1)
		}
	}

	c := make(chan *dbus.Signal, 10)
	conn.Signal(c)

	// Check initial connectivity via NetworkManager first (Paper Pro OS 3.29+).
	nmObj := conn.Object("org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager")
	if prop, err := nmObj.GetProperty("org.freedesktop.NetworkManager.State"); err == nil {
		debug("Initial NetworkManager State:", fmt.Sprintf("%v", prop.Value()))
		if nmStateIsOnline(prop.Value()) {
			notifyOnline(x)
		}
	}

	// Also check systemd-networkd initial state (legacy rM1/rM2).
	netObj := conn.Object("org.freedesktop.network1", "/org/freedesktop/network1")
	if prop, err := netObj.GetProperty("org.freedesktop.network1.Manager.OperationalState"); err == nil {
		state := fmt.Sprintf("%v", prop.Value())
		debug("Initial networkd OperationalState:", state)
		if strings.Contains(state, "routable") {
			notifyOnline(x)
		}
	}

	for v := range c {
		debug("dbus signal:", v.Name, fmt.Sprintf("%v", v.Body))
		if v.Name == "org.freedesktop.NetworkManager.StateChanged" && len(v.Body) > 0 {
			if nmStateIsOnline(v.Body[0]) {
				notifyOnline(x)
			}
			continue
		}
		if v.Name == "org.freedesktop.DBus.Properties.PropertiesChanged" && len(v.Body) >= 2 {
			if iface, ok := v.Body[0].(string); ok && iface == "org.freedesktop.NetworkManager" {
				if changed, ok := v.Body[1].(map[string]dbus.Variant); ok {
					if stVar, ok := changed["State"]; ok && nmStateIsOnline(stVar.Value()) {
						notifyOnline(x)
						continue
					}
					if connVar, ok := changed["Connectivity"]; ok {
						// NM_CONNECTIVITY_FULL = 4
						if fmt.Sprintf("%v", connVar.Value()) == "4" {
							notifyOnline(x)
							continue
						}
					}
				}
			}
		}
		str := fmt.Sprintf("%v", v.Body)
		if strings.Contains(str, "routable") {
			notifyOnline(x)
		}
	}
}


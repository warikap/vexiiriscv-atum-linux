# Platform Designer system of the blinky example (run by qsys-script inside the
# project directory, see QSYS_TCL in ../../Makefile): only the Reset Release IP.
# Quartus expects this IP in every Agilex 3 design (Critical Warning 20759
# otherwise); it also brings its own SDC for the SDM-side control register.
package require qsys

create_system blinky_sys
set_project_property DEVICE_FAMILY {Agilex 3}
set_project_property DEVICE {A3CZ135BB18AE7S}

# ninit_done: high until the whole device has entered user mode
add_instance reset_release intel_user_rst_clkgate
add_interface ninit_done conduit end
set_interface_property ninit_done EXPORT_OF reset_release.ninit_done

save_system blinky_sys.qsys

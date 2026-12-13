# Apply USE_DSP to all hierarchical instances of class_sum_argmax.
# This XDC is enabled for synthesis only by build_zcu102.tcl.

set dsp_targets [get_cells -hier -filter {REF_NAME == class_sum_argmax}]

if {[llength $dsp_targets] == 0} {
    error "DSP mapping constraint did not find a class_sum_argmax hierarchy. Check elaborated hierarchy and filelist inclusion."
}

set_property USE_DSP yes $dsp_targets
puts "USE_DSP=yes applied to class_sum_argmax cell(s): $dsp_targets"

# haha.sdc  ——  MAX 10 10M08SAM153C8G @ 12 MHz
create_clock -name clk_12m -period 83.333 [get_ports clk_12m]
derive_clock_uncertainty

# 按键与拨码是异步输入，芯片内部已做两级同步
set_false_path -from [get_ports {key1_n key2_n key3_n key4_n}]
set_false_path -from [get_ports {sw_target[*]}]

# 灯与数码管为纯组合输出，不需要时序约束
set_false_path -to [get_ports {led[*]}]
set_false_path -to [get_ports {seg1[*] seg2[*] dig1 dig2}]

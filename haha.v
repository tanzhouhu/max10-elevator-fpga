//=============================================================================
//  haha.v  ——  1~F 层电梯楼层运行控制电路
//  器件：Intel/Altera MAX 10  10M08SAM153C8G      工程：D:/Altera/DEMO/haha
//  本板资源：12 MHz 时钟 / 4 个按键 / 4 位拨码 / 8 只 LED / 2 位共阴数码管
//
//  操作：
//    sw_target[3:0]  拨码设定目标楼层 1~F（0000 表示改用 K3/K4 设定）
//    K1              启动（运行中按下无效，要等本次指令完成）
//    K2              复位，回到 1 层待机
//    K3              待机且拨码=0000：目标 +1
//                    门动作时：门开着按 → 提前关门；关门途中按 → 重新开门（有人还要上）
//    K4              待机且拨码=0000：目标 -1
//                    运行途中：拨码拨到新楼层后按 K4 = 改目标；
//                              拨码拨到 0000 后按 K4 = 取消本次指令，就地停在当前层
//
//  显示：
//    左管 seg1       目标楼层（待机时显示拨码值，运行中显示已锁存的目标）
//                    保持 10 s 期间临时改为显示剩余秒数 9→0
//    右管 seg2       当前楼层（1~F），到站进门前闪 3 下作为到站提示
//    led[7:0]        分时复用：运行时 8 灯逐层点亮表示进度，
//                    到站后同一组 8 灯做开门/保持/关门动画
//
//  时间：层高 3.0 m，v=1.5 m/s，a=0.75 m/s^2 → 单层 4.0 s（T_FLOOR_MS=4000）
//        停站 14 s = 开门 2 + 保持 10 + 关门 2（门动作放慢一倍，看得清）
//=============================================================================
`timescale 1ns/1ps
`default_nettype none

//=============================================================================
//  顶层
//=============================================================================
module haha #(
    parameter integer CLK_FREQ   = 12_000_000,   // 板载 12 MHz
    parameter integer T_FLOOR_MS = 4000,         // 单层运行时间，演示可改 1000
    parameter integer T_OPEN_MS  = 2000,         // 开门 2 s（原 1000，放慢一倍）
    parameter integer T_HOLD_MS  = 10000,        // 保持 10 s
    parameter integer T_CLOSE_MS = 2000          // 关门 2 s（原 1000，放慢一倍）
)(
    input  wire       clk_12m,
    input  wire       key1_n,       // K1 启动
    input  wire       key2_n,       // K2 复位
    input  wire       key3_n,       // K3 目标 +1
    input  wire       key4_n,       // K4 目标 -1
    input  wire [3:0] sw_target,    // 拨码：目标楼层
    output wire [7:0] led,          // 8 只 LED（低电平点亮）
    output wire [6:0] seg1,         // 右管：当前楼层
    output wire [6:0] seg2,         // 左管：目标楼层
    output wire       dig1,         // 位选，低电平使能
    output wire       dig2
);

    //--------------------------------------------------------- 上电复位
    reg [15:0] por_cnt = 16'd0;
    reg        por_n   = 1'b0;

    always @(posedge clk_12m) begin
        if (por_cnt != 16'hFFFF) begin
            por_cnt <= por_cnt + 16'd1;
            por_n   <= 1'b0;
        end else begin
            por_n   <= 1'b1;
        end
    end

    // K2 作为复位键：异步置位、同步释放
    reg rst_a, rst_b;

    always @(posedge clk_12m or negedge key2_n) begin
        if (!key2_n) begin
            rst_a <= 1'b0;
            rst_b <= 1'b0;
        end else begin
            rst_a <= 1'b1;
            rst_b <= rst_a;
        end
    end

    wire rst_n = por_n & rst_b;

    //--------------------------------------------------------- 节拍与按键
    wire tick_ms;

    elev_tick #(.CLK_FREQ(CLK_FREQ)) u_tick (
        .clk     (clk_12m),
        .rst_n   (rst_n),
        .tick_ms (tick_ms)
    );

    wire p_start, p_k3, p_k4;

    elev_key u_k1 (.clk(clk_12m), .rst_n(rst_n), .tick_ms(tick_ms),
                   .key_n(key1_n), .key_pulse(p_start));
    elev_key u_k3 (.clk(clk_12m), .rst_n(rst_n), .tick_ms(tick_ms),
                   .key_n(key3_n), .key_pulse(p_k3));
    elev_key u_k4 (.clk(clk_12m), .rst_n(rst_n), .tick_ms(tick_ms),
                   .key_n(key4_n), .key_pulse(p_k4));

    //--------------------------------------------------------- 目标楼层
    wire [3:0] floor_cur, floor_tgt;
    wire       dir_up, busy, in_run, in_door;
    wire [7:0] led_run, led_door;
    wire [15:0] door_ms;
    wire [3:0]  hold_sec;

    reg [3:0] tgt_sel;

    always @(posedge clk_12m or negedge rst_n) begin
        if (!rst_n) begin
            tgt_sel <= 4'd1;
        end else if (!busy) begin
            if (p_k3) begin
                tgt_sel <= (tgt_sel >= 4'd15) ? 4'd1 : tgt_sel + 4'd1;
            end else if (p_k4) begin
                tgt_sel <= (tgt_sel <= 4'd1) ? 4'd15 : tgt_sel - 4'd1;
            end
        end
    end

    // 拨码优先；拨码全 0 时用 K3/K4 的设定值
    wire [3:0] tgt_pre = (sw_target != 4'd0) ? sw_target : tgt_sel;

    //--------------------------------------------------------- 核心控制
    elev_ctrl #(
        .T_FLOOR_MS (T_FLOOR_MS),
        .T_OPEN_MS  (T_OPEN_MS),
        .T_HOLD_MS  (T_HOLD_MS),
        .T_CLOSE_MS (T_CLOSE_MS)
    ) u_ctrl (
        .clk         (clk_12m),
        .rst_n       (rst_n),
        .tick_ms     (tick_ms),
        .start_pulse (p_start),
        .close_pulse (p_k3),                     // K3：门开着时提前关门
        .retarget_pulse(p_k4),                   // K4：运行途中改目标 / 取消
        .target_in   (tgt_pre),
        .target_zero (sw_target == 4'd0),        // 拨码全 0 时 K4 表示"取消"
        .floor_cur   (floor_cur),
        .floor_tgt   (floor_tgt),
        .dir_up      (dir_up),
        .busy        (busy),
        .in_run      (in_run),
        .in_door     (in_door),
        .led_run     (led_run),
        .led_door    (led_door),
        .door_ms     (door_ms),
        .hold_sec    (hold_sec)
    );

    //--------------------------------------------------------- 显示
    wire [3:0] tgt_show = busy ? floor_tgt : tgt_pre;

    // 保持阶段窗口：门已全开、还没开始关
    localparam [15:0] HOLD_BEGIN = T_OPEN_MS[15:0];
    localparam [15:0] HOLD_END   = T_OPEN_MS[15:0] + T_HOLD_MS[15:0];

    wire holding = in_door && (door_ms >= HOLD_BEGIN) && (door_ms < HOLD_END);

    // 到站闪烁：进门前 1.5 s 内右管按 256 ms 一明一暗，正好闪 3 下
    wire blink = in_door && (door_ms < 16'd1536) && door_ms[8];

    // 左管：保持 10 s 内显示剩余秒数，其余时间显示目标楼层
    wire [3:0]  left_val = holding ? hold_sec : tgt_show;
    wire [6:0]  seg2_raw;

    // 板上实测：seg1 驱动左边那只管，seg2 驱动右边那只管
    seg7_hex u_s1 (.hex(left_val),  .seg(seg1));       // 左管：目标楼层 / 倒计时
    seg7_hex u_s2 (.hex(floor_cur), .seg(seg2_raw));   // 右管：当前楼层

    assign seg2 = blink ? 7'b0000000 : seg2_raw;       // 到站闪烁时消隐右管

    assign dig1 = 1'b0;                            // 共阴位选，低电平使能
    assign dig2 = 1'b0;

    //--------------------------------------------------------- 8 只 LED
    // 运行与门动画在时间上不重叠，8 只灯分时复用同一组
    // led[0] 放最下面（上行从它开始），门动画里 led[0] 是最外侧
    wire [7:0] led_bus = in_door ? led_door : (in_run ? led_run : 8'h00);

    assign led = ~led_bus;                         // 低电平点亮；若板上高电平点亮，去掉 ~

endmodule

//=============================================================================
//  1 ms 节拍发生器（单周期使能，不是时钟）
//=============================================================================
module elev_tick #(
    parameter integer CLK_FREQ = 12_000_000
)(
    input  wire clk,
    input  wire rst_n,
    output reg  tick_ms
);
    localparam integer DIV = CLK_FREQ / 1000;
    localparam integer W   = (DIV > 1) ? $clog2(DIV) : 1;

    reg [W-1:0] cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= {W{1'b0}};
            tick_ms <= 1'b0;
        end else if (cnt == DIV-1) begin
            cnt     <= {W{1'b0}};
            tick_ms <= 1'b1;
        end else begin
            cnt     <= cnt + 1'b1;
            tick_ms <= 1'b0;
        end
    end
endmodule

//=============================================================================
//  按键：两级同步 + 20 ms 消抖 + 按下单脉冲（按键低有效）
//=============================================================================
module elev_key #(
    parameter integer DEBOUNCE_MS = 20
)(
    input  wire clk,
    input  wire rst_n,
    input  wire tick_ms,
    input  wire key_n,
    output reg  key_pulse
);
    reg [1:0] sync;
    reg       key_stable;
    reg [7:0] cnt_ms;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sync       <= 2'b11;
            key_stable <= 1'b1;
            cnt_ms     <= 8'd0;
            key_pulse  <= 1'b0;
        end else begin
            sync      <= {sync[0], key_n};
            key_pulse <= 1'b0;

            if (sync[1] != key_stable) begin
                if (tick_ms) begin
                    if (cnt_ms == DEBOUNCE_MS-1) begin
                        cnt_ms     <= 8'd0;
                        key_stable <= sync[1];
                        key_pulse  <= ~sync[1];          // 稳定到"按下"才出脉冲
                    end else begin
                        cnt_ms <= cnt_ms + 1'b1;
                    end
                end
            end else begin
                cnt_ms <= 8'd0;
            end
        end
    end
endmodule

//=============================================================================
//  十六进制 → 七段译码（共阴，1 段点亮）
//  位序 seg[6]=g seg[5]=f seg[4]=e seg[3]=d seg[2]=c seg[1]=b seg[0]=a
//  与本板原 seg_decoder 完全一致：0 = 7'b0111111
//=============================================================================
module seg7_hex (
    input  wire [3:0] hex,
    output wire [6:0] seg
);
    reg [6:0] s;

    always @* begin
        case (hex)
            4'd0:    s = 7'b0111111;   // a b c d e f
            4'd1:    s = 7'b0000110;   // b c
            4'd2:    s = 7'b1011011;   // a b d e g
            4'd3:    s = 7'b1001111;   // a b c d g
            4'd4:    s = 7'b1100110;   // b c f g
            4'd5:    s = 7'b1101101;   // a c d f g
            4'd6:    s = 7'b1111101;   // a c d e f g
            4'd7:    s = 7'b0000111;   // a b c
            4'd8:    s = 7'b1111111;   // 全亮
            4'd9:    s = 7'b1101111;   // a b c d f g
            4'd10:   s = 7'b1110111;   // A  = a b c e f g
            4'd11:   s = 7'b1111100;   // b  = c d e f g
            4'd12:   s = 7'b0111001;   // C  = a d e f
            4'd13:   s = 7'b1011110;   // d  = b c d e g
            4'd14:   s = 7'b1111001;   // E  = a d e f g
            default: s = 7'b1110001;   // F  = a e f g
        endcase
    end

    assign seg = s;
endmodule

//=============================================================================
//  运行核心：状态机 + 楼层计数 + 门流程 + 两组灯
//=============================================================================
module elev_ctrl #(
    parameter integer T_FLOOR_MS = 4000,
    parameter integer T_OPEN_MS  = 2000,
    parameter integer T_HOLD_MS  = 10000,
    parameter integer T_CLOSE_MS = 2000
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       tick_ms,
    input  wire       start_pulse,
    input  wire       close_pulse,       // 门动作键：开→关 / 关→开
    input  wire       retarget_pulse,    // 运行途中改目标 / 取消
    input  wire [3:0] target_in,
    input  wire       target_zero,       // 拨码全 0，表示按 K4 是"取消"

    output reg  [3:0] floor_cur,
    output reg  [3:0] floor_tgt,
    output reg        dir_up,
    output wire       busy,
    output wire       in_run,
    output wire       in_door,
    output reg  [7:0] led_run,
    output reg  [7:0] led_door,

    output reg  [15:0] door_ms,          // 门流程计时，顶层用它做"到站闪烁"
    output reg  [3:0]  hold_sec          // 保持阶段剩余秒数，9→0
);
    localparam integer STEP_MS    = T_FLOOR_MS / 8;
    localparam integer DOOR_TOTAL = T_OPEN_MS + T_HOLD_MS + T_CLOSE_MS;
    localparam [15:0]  CLOSE_START = T_OPEN_MS[15:0] + T_HOLD_MS[15:0];  // 关门起点(ms)
    localparam [3:0]   HOLD_SEC_0  = 4'd9;   // 倒计时起点 = T_HOLD_MS/1000 - 1（保持 10 s 时是 9）

    localparam [1:0] S_IDLE = 2'd0,
                     S_RUN  = 2'd1,
                     S_DOOR = 2'd2;

    reg [1:0]  state;
    reg [15:0] floor_ms, step_ms;
    reg [9:0]  hold_ms;                  // 秒内毫秒计数 0~999

    assign busy    = (state != S_IDLE);
    assign in_run  = (state == S_RUN);
    assign in_door = (state == S_DOOR);

    //--------------------------------------------------------- 主状态机
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            floor_cur <= 4'd1;
            floor_tgt <= 4'd1;
            dir_up    <= 1'b1;
            floor_ms  <= 16'd0;
            step_ms   <= 16'd0;
            door_ms   <= 16'd0;
            hold_sec  <= HOLD_SEC_0;
            hold_ms   <= 10'd0;
            led_run   <= 8'h00;
        end else begin
            case (state)

            //---------------- 待机 ----------------
            S_IDLE: begin
                floor_ms <= 16'd0;
                step_ms  <= 16'd0;
                door_ms  <= 16'd0;
                led_run  <= 8'h00;

                if (start_pulse && (target_in != 4'd0)) begin
                    floor_tgt <= target_in;
                    dir_up    <= (target_in > floor_cur);

                    if (target_in == floor_cur) begin
                        state    <= S_DOOR;                 // 同层：直接开门
                        hold_sec <= HOLD_SEC_0;
                        hold_ms  <= 10'd0;
                    end else begin
                        state   <= S_RUN;
                        led_run <= (target_in > floor_cur) ? 8'h01 : 8'h80;
                    end
                end
            end

            //---------------- 运行 ----------------
            S_RUN: begin
                if (retarget_pulse) begin
                    // ---- 运行途中改指令 ----
                    floor_ms <= 16'd0;              // 本层重新起算
                    step_ms  <= 16'd0;

                    if (target_zero) begin
                        // 拨码全 0 → 取消本次指令，就地停在当前层
                        led_run   <= 8'h00;
                        floor_tgt <= floor_cur;
                        state     <= S_IDLE;
                    end else if (target_in == floor_cur) begin
                        // 新目标就是当前层 → 直接开门
                        led_run   <= 8'h00;
                        door_ms   <= 16'd0;
                        hold_sec  <= HOLD_SEC_0;
                        hold_ms   <= 10'd0;
                        floor_tgt <= target_in;
                        state     <= S_DOOR;
                    end else begin
                        // 换目标，必要时换方向
                        floor_tgt <= target_in;
                        dir_up    <= (target_in > floor_cur);
                        led_run   <= (target_in > floor_cur) ? 8'h01 : 8'h80;
                    end

                end else if (tick_ms) begin
                    // 进度灯：每 STEP_MS 移位，串入 1 逐个累加点亮
                    if (step_ms == STEP_MS-1) begin
                        step_ms <= 16'd0;
                        led_run <= dir_up ? {led_run[6:0], 1'b1}
                                          : {1'b1, led_run[7:1]};
                    end else begin
                        step_ms <= step_ms + 1'b1;
                    end

                    // 层计时：走满一层 → 楼层 ±1
                    if (floor_ms == T_FLOOR_MS-1) begin
                        floor_ms <= 16'd0;
                        if (dir_up) begin
                            floor_cur <= floor_cur + 4'd1;
                            led_run   <= 8'h01;                 // 新一层从下重新点亮
                            if ((floor_cur + 4'd1) == floor_tgt) begin
                                state    <= S_DOOR;             // 预判法，避开竞争
                                hold_sec <= HOLD_SEC_0;
                                hold_ms  <= 10'd0;
                            end
                        end else begin
                            floor_cur <= floor_cur - 4'd1;
                            led_run   <= 8'h80;
                            if ((floor_cur - 4'd1) == floor_tgt) begin
                                state    <= S_DOOR;
                                hold_sec <= HOLD_SEC_0;
                                hold_ms  <= 10'd0;
                            end
                        end
                    end else begin
                        floor_ms <= floor_ms + 1'b1;
                    end
                end
            end

            //---------------- 门流程 ----------------
            S_DOOR: begin
                if (close_pulse) begin
                    // K3：门开着（开门/保持阶段）→ 提前关门；
                    //     正在关门 → 重新开门，保持时间重新给满（有人还要上）
                    if (door_ms < CLOSE_START) begin
                        door_ms  <= CLOSE_START - 16'd1;
                        hold_sec <= 4'd0;
                    end else begin
                        door_ms  <= 16'd0;
                        hold_sec <= HOLD_SEC_0;
                        hold_ms  <= 10'd0;
                    end
                end else if (tick_ms) begin
                    if (door_ms == DOOR_TOTAL-1) begin
                        door_ms <= 16'd0;
                        state   <= S_IDLE;                      // 门关好，任务结束
                    end else begin
                        door_ms <= door_ms + 1'b1;
                    end

                    // 保持阶段：每秒把剩余秒数减 1（9→0）
                    if ((door_ms >= T_OPEN_MS[15:0]) && (door_ms < CLOSE_START)) begin
                        if (hold_ms == 10'd999) begin
                            hold_ms  <= 10'd0;
                            if (hold_sec != 4'd0) hold_sec <= hold_sec - 4'd1;
                        end else begin
                            hold_ms <= hold_ms + 10'd1;
                        end
                    end
                end
            end

            default: state <= S_IDLE;
            endcase
        end
    end

    //--------------------------------------------------------- 门动画灯
    //  led[0]~led[7] = L1~L8，L1/L8 在最外侧，L4/L5 是门缝
    reg [1:0] ph;

    always @* begin
        led_door = 8'h00;
        ph       = 2'd0;

        if (state == S_DOOR) begin
            if (door_ms < T_OPEN_MS) begin
                // 开门：由中间向两边逐个点亮
                if      (door_ms >= 3*(T_OPEN_MS/4)) ph = 2'd3;
                else if (door_ms >= 2*(T_OPEN_MS/4)) ph = 2'd2;
                else if (door_ms >= 1*(T_OPEN_MS/4)) ph = 2'd1;
                else                                 ph = 2'd0;

                case (ph)
                    2'd0:    led_door = 8'b0001_1000;
                    2'd1:    led_door = 8'b0011_1100;
                    2'd2:    led_door = 8'b0111_1110;
                    default: led_door = 8'b1111_1111;
                endcase

            end else if (door_ms < CLOSE_START) begin
                led_door = 8'b1111_1111;                        // 保持 10 s

            end else begin
                // 关门：由两边向中间逐个熄灭（门扇合拢）
                if      (door_ms >= CLOSE_START + 3*(T_CLOSE_MS/4)) ph = 2'd3;
                else if (door_ms >= CLOSE_START + 2*(T_CLOSE_MS/4)) ph = 2'd2;
                else if (door_ms >= CLOSE_START + 1*(T_CLOSE_MS/4)) ph = 2'd1;
                else                                                ph = 2'd0;

                case (ph)
                    2'd0:    led_door = 8'b0111_1110;
                    2'd1:    led_door = 8'b0011_1100;
                    2'd2:    led_door = 8'b0001_1000;
                    default: led_door = 8'b0000_0000;            // 全灭 = 门已关
                endcase
            end
        end
    end
endmodule

`default_nettype wire

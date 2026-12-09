class hazard_sequence extends uvm_sequence #(hazard_transaction);
    `uvm_object_utils(hazard_sequence)

    function new(string name = "hazard_sequence");
        super.new(name);
    endfunction

    task body();
        hazard_transaction req;

        // ALU-to-use: RS1 forwarding from Memory
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1E = 5'd5;
        req.RdM = 5'd5;
        req.RegWriteM = 1'b1;
        finish_item(req);

        // ALU-to-use: RS2 forwarding from Memory
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs2E = 5'd6;
        req.RdM = 5'd6;
        req.RegWriteM = 1'b1;
        finish_item(req);

        // ALU-to-use: Both operands from Memory
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1E = 5'd7;
        req.Rs2E = 5'd7;
        req.RdM = 5'd7;
        req.RegWriteM = 1'b1;
        finish_item(req);

        // ALU-to-use: RS1 forwarding from Writeback
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1E = 5'd8;
        req.RdW = 5'd8;
        req.RegWriteW = 1'b1;
        finish_item(req);

        // ALU-to-use: RS2 forwarding from Writeback
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs2E = 5'd9;
        req.RdW = 5'd9;
        req.RegWriteW = 1'b1;
        finish_item(req);

        // Forwarding priority: Memory over Writeback
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1E = 5'd10;
        req.RdM = 5'd10;
        req.RdW = 5'd10;
        req.RegWriteM = 1'b1;
        req.RegWriteW = 1'b1;
        finish_item(req);

        // LOAD-to-use: RS1 dependency
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd11;
        req.RdE = 5'd11;
        req.ResultSrcE = 3'b001;
        finish_item(req);

        // LOAD-to-use: RS2 dependency
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs2D = 5'd12;
        req.RdE = 5'd12;
        req.ResultSrcE = 3'b001;
        finish_item(req);

        // LOAD-to-use: Both operands dependent
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd13;
        req.Rs2D = 5'd13;
        req.RdE = 5'd13;
        req.ResultSrcE = 3'b001;
        finish_item(req);

        // STORE-to-use: Store data depends on load result
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs2D = 5'd14;
        req.RdE = 5'd14;
        req.ResultSrcE = 3'b001;
        finish_item(req);

        // No load-use dependency
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd15;
        req.Rs2D = 5'd16;
        req.RdE = 5'd17;
        req.ResultSrcE = 3'b001;
        finish_item(req);

        // x0 must not cause a load-use stall
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd0;
        req.Rs2D = 5'd0;
        req.RdE = 5'd0;
        req.ResultSrcE = 3'b001;
        finish_item(req);

        // CSR-to-use: RS1 / RS2 dependency on a CSR read in E (1-cycle CSR-use stall)
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd18;
        req.RdE = 5'd18;
        req.ResultSrcE = 3'b100;
        finish_item(req);

        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs2D = 5'd19;
        req.RdE = 5'd19;
        req.ResultSrcE = 3'b100;
        finish_item(req);

        // CSR read in E without a dependency: no stall
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd20;
        req.RdE = 5'd21;
        req.ResultSrcE = 3'b100;
        finish_item(req);

        // Use stall together with a taken branch: StallF released (flush), StallIFU held
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs1D = 5'd22;
        req.RdE = 5'd22;
        req.ResultSrcE = 3'b100;
        req.PCSrcE = 1'b1;
        finish_item(req);

        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.Rs2D = 5'd23;
        req.RdE = 5'd23;
        req.ResultSrcE = 3'b001;
        req.TrapM = 1'b1;
        finish_item(req);

        // Bus and debugger stalls
        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.LSUStallM = 1'b1;
        req.PCSrcE = 1'b1;
        finish_item(req);

        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.ExternalStall = 1'b1;
        req.TrapM = 1'b1;
        finish_item(req);

        req = hazard_transaction::type_id::create("req");
        start_item(req);
        req.IFUStallF = 1'b1;
        finish_item(req);

        // Constrained-random: every input combination class, checked by the scoreboard.
        // Register dependencies are forced in ~30-40 % of the items so stalls/forwards are frequent.
        repeat (5000) begin
            req = hazard_transaction::type_id::create("req");
            start_item(req);
            if (!req.randomize() with { ResultSrcE inside {3'b000, 3'b001, 3'b010, 3'b011, 3'b100}; })
                `uvm_error("SEQ", "randomize failed")
            if ($urandom_range(0, 9) < 3) req.Rs1D = req.RdE;
            if ($urandom_range(0, 9) < 3) req.Rs2D = req.RdE;
            if ($urandom_range(0, 9) < 4) req.Rs1E = ($urandom_range(0, 1) ? req.RdM : req.RdW);
            if ($urandom_range(0, 9) < 4) req.Rs2E = ($urandom_range(0, 1) ? req.RdM : req.RdW);
            req.TrapM         = ($urandom_range(0, 9) == 0);
            req.mretM         = ($urandom_range(0, 9) == 0);
            req.LSUStallM     = ($urandom_range(0, 9) < 2);
            req.ExternalStall = ($urandom_range(0, 9) == 0);
            finish_item(req);
        end
    endtask
endclass

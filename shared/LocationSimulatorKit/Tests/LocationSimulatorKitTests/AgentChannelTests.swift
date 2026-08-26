import XCTest
@testable import LocationSimulatorKit

/// The agent reports results by printing a line the Mac parses out of xcodebuild's output.
/// That makes this string format load-bearing: if parsing breaks, the helper never learns the
/// device applied a location and reports a false failure.
final class AgentChannelTests: XCTestCase {

    func testAckLineRoundTrips() throws {
        let line = AgentChannel.ackLine(sequence: 7, applied: true, detail: "39.7392,-104.9903")
        let parsed = try XCTUnwrap(AgentChannel.parseAck(line))

        XCTAssertEqual(parsed.sequence, 7)
        XCTAssertTrue(parsed.applied)
        XCTAssertEqual(parsed.detail, "39.7392,-104.9903")
    }

    func testFailureAckRoundTrips() throws {
        let line = AgentChannel.ackLine(sequence: 3, applied: false, detail: "invalid-coordinate")
        let parsed = try XCTUnwrap(AgentChannel.parseAck(line))

        XCTAssertEqual(parsed.sequence, 3)
        XCTAssertFalse(parsed.applied)
        XCTAssertEqual(parsed.detail, "invalid-coordinate")
    }

    func testAckWithoutDetailParses() throws {
        let parsed = try XCTUnwrap(AgentChannel.parseAck(AgentChannel.ackLine(sequence: 1, applied: true)))
        XCTAssertEqual(parsed.sequence, 1)
        XCTAssertNil(parsed.detail)
    }

    /// The agent prints other lines too; they must not be mistaken for acknowledgements.
    func testNonAckMessagesAreIgnored() {
        XCTAssertNil(AgentChannel.parseAck("AGENT READY watching locsim-command.json"))
        XCTAssertNil(AgentChannel.parseAck(""))
        XCTAssertNil(AgentChannel.parseAck("ACK"))
        XCTAssertNil(AgentChannel.parseAck("ACK notanumber applied"))
    }

    /// A stop instruction is expressed as a command with no coordinate, so this predicate
    /// decides whether the device clears its location or moves it.
    func testStopInstructionDetection() {
        XCTAssertTrue(AgentCommand(sequence: 1, latitude: nil, longitude: nil).isStopInstruction)
        XCTAssertTrue(AgentCommand(sequence: 1, latitude: 35.0, longitude: nil).isStopInstruction)
        XCTAssertFalse(AgentCommand(sequence: 1, latitude: 35.0, longitude: -83.0).isStopInstruction)
    }

    func testCommandRoundTripsThroughJSON() throws {
        // This is the exact payload the helper writes into the agent's container.
        let command = AgentCommand(sequence: 42, latitude: 35.9606, longitude: -83.9207)
        let decoded = try JSONDecoder().decode(AgentCommand.self, from: JSONEncoder().encode(command))
        XCTAssertEqual(command, decoded)
    }
}

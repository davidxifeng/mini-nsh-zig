import {socketApi} from "nsh:rt";
const api = socketApi();
export const connect = api.connect;
export const WebSocketConnection = api.WebSocketConnection;
export default {connect};
